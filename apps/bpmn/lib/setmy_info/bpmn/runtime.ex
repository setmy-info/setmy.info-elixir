defmodule SetmyInfo.Bpmn.Runtime do
    @moduledoc """
    The engine's runtime on this node: one process through which every
    change of an instance goes, so two changes of one instance never race
    (the engine's work between two waits is short; the long work, the
    workers, runs outside it).

    ## Running

    An instance is started (`start_instance/4`) and runs in the engine until
    it waits. A user task opens a task in the tasklist; a service task
    writes a `:pending` step, which the runtime gives to its worker in a
    task of its own (`SetmyInfo.Bpmn.Worker`), at most `max_running_steps`
    at once. The worker's result goes back into the engine, which runs on to
    the next wait; a failure is tried again after `retry_backoff` while the
    task has retries left, and is then an incident an admin retries
    (`retry_step/2`). After every change the instance's status, variables
    and tasks are written (`bpmn_instances`, `bpmn_tasks`), and the engine
    writes its snapshot (`bpmn_snapshots`).

    ## Stopping and continuing

      * `prepare_shutdown/0`: no new instances, no new steps (they stay
        `:pending`); the running steps go on to their end, and their results
        still go into the instances. Tasks can still be completed.
        `cancel_shutdown/0` goes back to running.
      * `drain/1`: waits until no step runs, at most the time given.
      * A stop (the supervisor's): what still runs after a short wait is
        `:interrupted`, and the snapshot of every loaded instance is written.
      * The next start loads every instance that has not ended from its
        snapshot, so they wait where they were; interrupted steps of a
        resumable worker or task run again, the others are incidents. Steps
        this node left running without a stop (a kill) are interrupted too.

    `SetmyInfo.BpmnStarter.Participant` connects prepare and drain to the
    service's lifecycle (`SetmyInfo.Boot.Lifecycle`), so a `SIGTERM` drains
    before the service stops.

    One runtime per database: the steps carry the node that runs them, but
    two nodes would both load every instance. Run one replica (Kubernetes:
    `replicas: 1`, `strategy: Recreate`).
    """

    use GenServer

    require Logger

    alias SetmyInfo.Bpmn.Actor
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Definitions
    alias SetmyInfo.Bpmn.Deployments
    alias SetmyInfo.Bpmn.Engine
    alias SetmyInfo.Bpmn.Instances
    alias SetmyInfo.Bpmn.Persistence.SnapshotStore
    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Step
    alias SetmyInfo.Bpmn.Schema.Task, as: UserTask
    alias SetmyInfo.Bpmn.Steps
    alias SetmyInfo.Bpmn.Tasks
    alias SetmyInfo.Bpmn.Variables
    alias SetmyInfo.Bpmn.Workers

    @task_supervisor :setmy_info_bpmn_tasks
    @call_timeout 60_000
    # A stop without a drain before it (no lifecycle): how long the running steps get.
    @stop_wait 10_000

    @type error :: :not_found | :forbidden | :not_accepting | :invalid_state | String.t()

    @doc "The name of the task supervisor the workers run under."
    @spec task_supervisor() :: atom()
    def task_supervisor, do: @task_supervisor

    @doc false
    @spec child_spec(keyword()) :: Supervisor.child_spec()
    def child_spec(opts) do
        %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, shutdown: @stop_wait + 5_000}
    end

    @doc "Starts the runtime, registered as `SetmyInfo.Bpmn.Steps.runtime_name/0`."
    @spec start_link(keyword()) :: GenServer.on_start()
    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: Steps.runtime_name())

    @doc """
    Starts an instance of the newest definition of `key` that `actor`'s
    tenant sees, with `variables`: `{:ok, instance}` once it waits or ended.
    """
    @spec start_instance(Actor.t(), String.t(), String.t() | nil, map()) ::
            {:ok, Instance.t()} | {:error, error()}
    def start_instance(%Actor{} = actor, key, business_key, variables),
        do: call({:start, actor, key, business_key, variables})

    @doc "Completes the task `task_id` with `variables`: `{:ok, task}`."
    @spec complete_task(Actor.t(), String.t(), map()) :: {:ok, UserTask.t()} | {:error, error()}
    def complete_task(%Actor{} = actor, task_id, variables),
        do: call({:complete_task, actor, task_id, variables})

    @doc "An admin suspends the instance: no step starts, no task is completed."
    @spec suspend(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def suspend(%Actor{} = actor, instance_id), do: call({:suspend, actor, instance_id})

    @doc "An admin resumes the suspended instance."
    @spec resume(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def resume(%Actor{} = actor, instance_id), do: call({:resume, actor, instance_id})

    @doc "An admin ends the instance: its running steps are stopped, its tasks canceled."
    @spec terminate_instance(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def terminate_instance(%Actor{} = actor, instance_id),
        do: call({:terminate, actor, instance_id})

    @doc "An admin runs the failed or interrupted step again."
    @spec retry_step(Actor.t(), String.t()) :: {:ok, Step.t()} | {:error, error()}
    def retry_step(%Actor{} = actor, step_id), do: call({:retry, actor, step_id})

    @doc "No new instances and steps from now on; the running steps go on."
    @spec prepare_shutdown() :: :ok
    def prepare_shutdown, do: call(:prepare_shutdown)

    @doc "Back to running: new instances, and the pending steps run."
    @spec cancel_shutdown() :: :ok
    def cancel_shutdown, do: call(:cancel_shutdown)

    @doc "Waits until no step runs, at most `timeout` ms: `:ok` or `{:timeout, status}`."
    @spec drain(non_neg_integer()) :: :ok | {:timeout, map()}
    def drain(timeout),
        do: GenServer.call(Steps.runtime_name(), {:drain, timeout}, timeout + @call_timeout)

    @doc """
    The runtime's state, JSON-ready: `accepting`, `phase`, the instances
    loaded in the engine, the running steps, and the steps and instances of
    the database by status.
    """
    @spec status() :: map()
    def status, do: call(:status)

    defp call(message), do: GenServer.call(Steps.runtime_name(), message, @call_timeout)

    # --- the process ---

    @impl GenServer
    def init(_opts) do
        Process.flag(:trap_exit, true)

        state = %{
            phase: :running,
            engines: %{},
            engine_refs: %{},
            running: %{},
            drain_waiters: []
        }

        {:ok, state, {:continue, :recover}}
    end

    @impl GenServer
    def handle_continue(:recover, state) do
        Deployments.deploy_directory(Config.get().definitions_path)
        orphans = Steps.interrupt_orphans()
        if orphans != [], do: Logger.warning("BPMN: #{length(orphans)} steps were left running")

        state = Enum.reduce(Instances.unfinished(), state, &recover_instance/2)
        Enum.each(Steps.interrupted(), &recover_step/1)
        {:noreply, dispatch(state)}
    end

    @impl GenServer
    def handle_call({:start, actor, key, business_key, variables}, _from, state) do
        cond do
            state.phase != :running ->
                {:reply, {:error, :not_accepting}, state}

            not within?(variables) ->
                {:reply, {:error, "the variables are too large"}, state}

            true ->
                case Definitions.latest_visible(actor.tenant_id, key) do
                    nil -> {:reply, {:error, :not_found}, state}
                    definition -> start(state, definition, actor, business_key, variables)
                end
        end
    end

    def handle_call({:complete_task, actor, task_id, variables}, _from, state) do
        with %UserTask{} = task <- Tasks.get_for(actor, task_id) || not_found(),
             :ok <- check(task.status == :open, :invalid_state),
             :ok <- check(Tasks.may_work?(task, actor), :forbidden),
             :ok <- check(task.instance.status == :active, :invalid_state),
             :ok <- check(within?(variables), "the variables are too large") do
            complete_task(state, task, actor, variables)
        else
            {:error, reason} -> {:reply, {:error, reason}, state}
        end
    end

    def handle_call({:suspend, actor, id}, _from, state) do
        admin(state, actor, id, [:active, :incident], fn instance ->
            {:ok, Instances.update!(instance, status: :suspended)}
        end)
    end

    def handle_call({:resume, actor, id}, _from, state) do
        {:reply, reply, state} =
            admin(state, actor, id, [:suspended], fn instance ->
                {:ok, Instances.update!(instance, status: resumed_status(instance))}
            end)

        {:reply, reply, dispatch(state)}
    end

    def handle_call({:terminate, actor, id}, _from, state) do
        case visible_for_admin(actor, id) do
            {:ok, instance} ->
                if Instance.final?(instance),
                    do: {:reply, {:error, :invalid_state}, state},
                    else: end_instance(state, instance, :terminated, nil)

            {:error, reason} ->
                {:reply, {:error, reason}, state}
        end
    end

    def handle_call({:retry, actor, step_id}, _from, state) do
        with :ok <- check(actor.admin, :forbidden),
             %Step{} = step <- Steps.get_for_tenant(actor.tenant_id, step_id) || not_found(),
             :ok <- check(step.status in [:failed, :interrupted], :invalid_state),
             %Instance{} = instance <- Instances.get(step.instance_id),
             :ok <- check(instance.status in [:active, :incident], :invalid_state) do
            step = Steps.retry(step)

            if instance.status == :incident,
                do: Instances.update!(instance, status: :active, error: nil)

            {:reply, {:ok, step}, dispatch(state)}
        else
            {:error, reason} -> {:reply, {:error, reason}, state}
            nil -> {:reply, {:error, :not_found}, state}
        end
    end

    def handle_call(:prepare_shutdown, _from, state) do
        if state.phase == :running,
            do: Logger.warning("BPMN: preparing for shutdown, #{map_size(state.running)} steps run")

        {:reply, :ok, %{state | phase: :draining}}
    end

    def handle_call(:cancel_shutdown, _from, state),
        do: {:reply, :ok, dispatch(%{state | phase: :running})}

    def handle_call({:drain, timeout}, from, state) do
        if map_size(state.running) == 0 do
            {:reply, :ok, state}
        else
            timer = Process.send_after(self(), {:drain_timeout, from}, timeout)
            {:noreply, %{state | drain_waiters: [{from, timer} | state.drain_waiters]}}
        end
    end

    def handle_call(:status, _from, state), do: {:reply, status_view(state), state}

    @impl GenServer
    def handle_cast({:dispatch, _step_id}, state), do: {:noreply, dispatch(state)}

    @impl GenServer
    def handle_info(:dispatch, state), do: {:noreply, dispatch(state)}

    def handle_info({ref, result}, %{running: running} = state)
        when is_reference(ref) and is_map_key(running, ref) do
        Process.demonitor(ref, [:flush])
        {:noreply, state |> step_done(ref, result) |> after_step()}
    end

    def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
        cond do
            Map.has_key?(state.running, ref) ->
                result = {:error, "the worker exited: #{inspect(reason, limit: 5)}"}
                {:noreply, state |> step_done(ref, result) |> after_step()}

            Map.has_key?(state.engine_refs, ref) ->
                # The engine's process of an instance is gone; it is loaded again from
                # its snapshot when it is needed.
                {instance_id, engine_refs} = Map.pop(state.engine_refs, ref)
                engines = Map.delete(state.engines, instance_id)
                {:noreply, %{state | engine_refs: engine_refs, engines: engines}}

            true ->
                {:noreply, state}
        end
    end

    def handle_info({:drain_timeout, from}, state) do
        GenServer.reply(from, {:timeout, %{runningSteps: map_size(state.running)}})
        waiters = Enum.reject(state.drain_waiters, &match?({^from, _timer}, &1))
        {:noreply, %{state | drain_waiters: waiters}}
    end

    def handle_info(_message, state), do: {:noreply, state}

    @impl GenServer
    def terminate(_reason, state) do
        state = await_running(state, System.monotonic_time(:millisecond) + @stop_wait)
        ids = state.running |> Map.values() |> Enum.map(fn {step_id, _pid} -> step_id end)
        interrupted = Steps.interrupt(ids, "interrupted: the service stopped while it ran")
        if interrupted > 0, do: Logger.warning("BPMN: #{interrupted} running steps interrupted")
        Enum.each(state.engines, fn {instance_id, pid} -> save(instance_id, pid) end)
        :ok
    end

    # --- instances ---

    defp start(state, %Definition{} = definition, actor, business_key, variables) do
        variables = Variables.sanitize(variables)

        case Deployments.ensure_registered(definition.id) do
            :ok -> start_registered(state, definition, actor, business_key, variables)
            {:error, reason} -> {:reply, {:error, reason}, state}
        end
    end

    defp start_registered(state, definition, actor, business_key, variables) do
        instance = Instances.create!(definition, actor, business_key, variables)
        own = %{"bpmn_instance_id" => instance.id, "bpmn_tenant_id" => instance.tenant_id}
        data = Map.merge(variables, own)

        case Engine.start(Deployments.engine_key(definition.id), data) do
            {:ok, pid, engine_id} ->
                instance = Instances.update!(instance, engine_id: engine_id)
                state = track(state, instance.id, pid)
                run_engine(state, instance, pid, &Engine.activate/1)

            {:error, reason} ->
                {:reply, {:error, reason}, fail_instance(state, instance, reason)}
        end
    end

    defp complete_task(state, task, actor, variables) do
        instance = task.instance
        variables = Variables.sanitize(variables)

        case engine(state, instance) do
            {:ok, pid, state} ->
                case Engine.complete_user_task(pid, task.element_id, variables) do
                    :ok ->
                        task = Tasks.mark_completed(task, actor, variables)
                        {state, _instance} = sync(state, instance, pid)
                        {:reply, {:ok, task}, dispatch(state)}

                    {:error, reason} ->
                        {:reply, {:error, reason}, state}
                end

            {:error, reason, state} ->
                {:reply, {:error, reason}, state}
        end
    end

    # Runs `fun` on the engine's instance and writes what came of it.
    defp run_engine(state, instance, pid, fun) do
        case fun.(pid) do
            :ok ->
                {state, instance} = sync(state, instance, pid)
                {:reply, {:ok, instance}, dispatch(state)}

            {:error, reason} ->
                {:reply, {:error, reason}, state |> fail_instance(instance, reason) |> dispatch()}
        end
    end

    # The engine's status, variables and waiting user tasks into the database.
    defp sync(state, instance, pid) do
        data = Variables.sanitize(Engine.data(pid))
        model = model(instance.definition_id)
        Tasks.sync(instance, Engine.waiting_user_tasks(pid), model, data)

        status =
            case Engine.status(pid) do
                :completed -> :completed
                :terminated -> :terminated
                :error -> :failed
                _running_or_waiting -> instance.status
            end

        variables = if within?(data), do: data, else: instance.variables

        changes = [status: status, variables: variables]
        changes = if Instance.final?(status), do: [{:ended_at, now()} | changes], else: changes
        instance = Instances.update!(instance, changes)

        if Instance.final?(instance), do: {finish(state, instance), instance}, else: {state, instance}
    end

    defp fail_instance(state, instance, reason) do
        Logger.error("BPMN instance #{instance.id} failed: #{reason}")
        instance = Instances.update!(instance, status: :failed, error: reason, ended_at: now())
        finish(state, instance)
    end

    defp end_instance(state, instance, status, error) do
        state = stop_steps(state, instance.id)
        instance = Instances.update!(instance, status: status, error: error, ended_at: now())
        {:reply, {:ok, instance}, finish(state, instance)}
    end

    # An instance ended: its open steps and tasks canceled, its engine process gone, and
    # its snapshot too - except for a failed one, which stays for a look at what failed.
    defp finish(state, instance) do
        Steps.cancel_open(instance.id)
        Tasks.cancel_open(instance.id)

        if instance.engine_id && instance.status != :failed,
            do: SnapshotStore.delete(instance.engine_id)

        case Map.pop(state.engines, instance.id) do
            {nil, _engines} ->
                state

            {pid, engines} ->
                {refs, engine_refs} =
                    Map.split_with(state.engine_refs, fn {_ref, id} -> id == instance.id end)

                Enum.each(Map.keys(refs), &Process.demonitor(&1, [:flush]))
                Engine.stop(pid)
                %{state | engines: engines, engine_refs: engine_refs}
        end
    end

    # The engine's process of `instance`, loaded from its snapshot when it is not running.
    defp engine(state, instance) do
        case Map.fetch(state.engines, instance.id) do
            {:ok, pid} ->
                {:ok, pid, state}

            :error ->
                with :ok <- check(is_binary(instance.engine_id), "the instance has no engine state"),
                     :ok <- Deployments.ensure_registered(instance.definition_id),
                     {:ok, pid} <- Engine.load(instance.engine_id) do
                    {:ok, pid, track(state, instance.id, pid)}
                else
                    {:error, reason} -> {:error, reason, state}
                end
        end
    end

    defp track(state, instance_id, pid) do
        ref = Process.monitor(pid)

        %{
            state
            | engines: Map.put(state.engines, instance_id, pid),
                engine_refs: Map.put(state.engine_refs, ref, instance_id)
        }
    end

    defp recover_instance(instance, state) do
        case engine(state, instance) do
            {:ok, _pid, state} ->
                state

            {:error, reason, state} ->
                fail_instance(state, instance, "cannot be loaded after a restart: #{reason}")
        end
    end

    defp recover_step(%Step{} = step) do
        if Steps.resumable?(step) do
            Logger.info("BPMN step #{step.id} (#{step.element_id}) resumes")
            Steps.requeue(step)
        else
            incident(step.instance_id, "step #{step.element_id} was interrupted by a stop; retry it")
        end
    end

    defp incident(instance_id, error) do
        case Instances.get(instance_id) do
            %Instance{status: status} = instance when status in [:active, :incident] ->
                Instances.update!(instance, status: :incident, error: error)

            _ended_or_suspended ->
                :ok
        end
    end

    defp resumed_status(instance) do
        failed? =
            instance.id
            |> Steps.list()
            |> Enum.any?(&(&1.status in [:failed, :interrupted]))

        if failed?, do: :incident, else: :active
    end

    defp admin(state, actor, id, from_statuses, fun) do
        with {:ok, instance} <- visible_for_admin(actor, id),
             :ok <- check(instance.status in from_statuses, :invalid_state) do
            {:reply, fun.(instance), state}
        else
            {:error, reason} -> {:reply, {:error, reason}, state}
        end
    end

    defp visible_for_admin(actor, id) do
        cond do
            not actor.admin -> {:error, :forbidden}
            instance = Instances.get_visible(actor, id) -> {:ok, instance}
            true -> {:error, :not_found}
        end
    end

    # --- steps ---

    # Starts the runnable pending steps while there is room, unless the service drains.
    defp dispatch(%{phase: :running} = state) do
        room = max(Config.get().max_running_steps - map_size(state.running), 0)
        room |> Steps.runnable() |> Enum.reduce(state, &run_step/2)
    end

    defp dispatch(state), do: state

    defp run_step(%Step{} = step, state) do
        case Steps.job(step) do
            {:ok, job, worker} ->
                step = Steps.mark_running(step)
                job = %{job | attempt: step.attempt}
                task = Task.Supervisor.async_nolink(@task_supervisor, Workers, :run, [worker, job])
                %{state | running: Map.put(state.running, task.ref, {step.id, task.pid})}

            {:error, reason} ->
                {:failed, step} = Steps.fail(%{step | attempt: step.retries + 1}, reason)
                incident(step.instance_id, "step #{step.element_id}: #{reason}")
                state
        end
    end

    defp step_done(state, ref, result) do
        {{step_id, _pid}, running} = Map.pop(state.running, ref)
        state = %{state | running: running}

        case Steps.get(step_id) do
            %Step{status: :running} = step -> step_result(state, step, result)
            _canceled_or_gone -> state
        end
    end

    defp step_result(state, step, {:ok, variables}) do
        step = Steps.complete(step, variables)

        case Instances.get(step.instance_id) do
            %Instance{} = instance ->
                if Instance.final?(instance),
                    do: state,
                    else: continue(state, instance, step, Variables.sanitize(variables))

            nil ->
                state
        end
    end

    defp step_result(state, step, {:bpmn_error, code, message}),
        do: step_result(state, step, {:error, "BPMN error #{code}: #{message}"})

    defp step_result(state, step, {:error, reason}) do
        case Steps.fail(step, reason) do
            {:retry, _step} ->
                Process.send_after(self(), :dispatch, Config.get().retry_backoff + 100)
                state

            {:failed, step} ->
                Logger.warning("BPMN step #{step.id} (#{step.element_id}) failed: #{reason}")
                incident(step.instance_id, "step #{step.element_id} failed: #{reason}")
                state
        end
    end

    defp continue(state, instance, step, variables) do
        case engine(state, instance) do
            {:ok, pid, state} ->
                case Engine.complete_service_task(pid, step.element_id, variables) do
                    :ok -> state |> sync(instance, pid) |> elem(0)
                    {:error, reason} -> fail_instance(state, instance, reason)
                end

            {:error, reason, state} ->
                fail_instance(state, instance, reason)
        end
    end

    # After a step: the next ones, and the drains that wait for none to run.
    defp after_step(state) do
        state = dispatch(state)

        if map_size(state.running) == 0 do
            Enum.each(state.drain_waiters, fn {from, timer} ->
                Process.cancel_timer(timer)
                GenServer.reply(from, :ok)
            end)

            %{state | drain_waiters: []}
        else
            state
        end
    end

    defp stop_steps(state, instance_id) do
        {stopped, running} =
            Map.split_with(state.running, fn {_ref, {step_id, _pid}} ->
                step_of?(step_id, instance_id)
            end)

        Enum.each(stopped, fn {ref, {_step_id, pid}} ->
            Process.demonitor(ref, [:flush])
            Task.Supervisor.terminate_child(@task_supervisor, pid)
        end)

        %{state | running: running}
    end

    defp step_of?(step_id, instance_id) do
        case Steps.get(step_id) do
            %Step{instance_id: ^instance_id} -> true
            _other -> false
        end
    end

    # At a stop: the results of the steps that end in time still go into their instances.
    defp await_running(%{running: running} = state, _deadline) when map_size(running) == 0,
        do: state

    defp await_running(%{running: running} = state, deadline) do
        left = deadline - System.monotonic_time(:millisecond)

        receive do
            {ref, result} when is_reference(ref) and is_map_key(running, ref) ->
                Process.demonitor(ref, [:flush])
                state |> step_done(ref, result) |> await_running(deadline)

            {:DOWN, ref, :process, _pid, reason} when is_map_key(running, ref) ->
                state
                |> step_done(ref, {:error, "the worker exited: #{inspect(reason, limit: 5)}"})
                |> await_running(deadline)
        after
            max(left, 0) -> state
        end
    end

    defp save(instance_id, pid) do
        case Engine.save(pid) do
            :ok -> :ok
            {:error, reason} -> Logger.error("BPMN instance #{instance_id} not saved: #{reason}")
        end
    catch
        :exit, reason -> Logger.error("BPMN instance #{instance_id} not saved: #{inspect(reason)}")
    end

    defp model(definition_id) do
        case Definitions.model(definition_id) do
            {:ok, model, _definition} -> model
            {:error, _reason} -> nil
        end
    end

    defp status_view(state) do
        %{
            accepting: state.phase == :running,
            phase: state.phase,
            node: Config.get().node,
            loadedInstances: map_size(state.engines),
            runningSteps: map_size(state.running),
            maxRunningSteps: Config.get().max_running_steps,
            steps: Steps.counts(),
            instances: Instances.counts()
        }
    end

    defp now, do: DateTime.utc_now()

    defp within?(variables), do: Variables.within?(variables, Config.get().max_variables_bytes)

    defp not_found, do: {:error, :not_found}

    defp check(true, _error), do: :ok
    defp check(false, error), do: {:error, error}
end
