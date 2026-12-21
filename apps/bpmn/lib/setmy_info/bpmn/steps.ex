defmodule SetmyInfo.Bpmn.Steps do
    @moduledoc """
    The worker steps of the instances (`bpmn_steps`): what happens when a
    token reaches a service task, and the step's states from there
    (`SetmyInfo.Bpmn.Schema.Step`).

    Reaching a service task (`reach/2`, called by the engine's handler)
    writes a `:pending` step with the instance's variables and tells the
    runtime, which runs the worker when it may (`SetmyInfo.Bpmn.Runtime`).
    Reaching it again while its step is open (the engine loaded the
    instance from a snapshot and repeats the task) is the same step: a
    worker never runs twice for one token. A task with the header
    `async` `"false"` runs its worker right there, in the engine, so a
    `{:bpmn_error, ...}` reaches the task's error boundary event; keep those
    short.
    """

    import Ecto.Query

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Definitions
    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.Bpmn.Model
    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Step
    alias SetmyInfo.Bpmn.Variables
    alias SetmyInfo.Bpmn.Worker
    alias SetmyInfo.Bpmn.Workers

    # The registered name of SetmyInfo.Bpmn.Runtime, an atom rather than the
    # module: a step only casts to it, with no module dependency back to it.
    @runtime :setmy_info_bpmn_runtime

    @doc "The registered name of the runtime."
    @spec runtime_name() :: atom()
    def runtime_name, do: @runtime

    @doc """
    A token reached the service task `element_id` of the instance of
    `data` (the process data): the answer to the engine's service task
    handler, `{:async, step_id}` while the worker runs outside the engine.
    """
    @spec reach(String.t() | nil, map()) :: {:async, integer()} | Worker.result()
    def reach(element_id, data) do
        with {:ok, instance} <- instance(data),
             {:ok, model, definition} <- Definitions.model(instance.definition_id),
             {:ok, task} <- task(model, element_id),
             {:ok, worker} <- worker(task) do
            case open_step(instance.id, element_id) do
                %Step{} = step -> {:async, step.id}
                nil -> begin(instance, definition, task, worker, data)
            end
        end
    end

    @doc """
    The job of `step` for its worker: `{:ok, job, worker}`, or
    `{:error, reason}` when its definition or worker is gone.
    """
    @spec job(Step.t()) :: {:ok, Job.t(), module()} | {:error, String.t()}
    def job(%Step{} = step) do
        with %Instance{} = instance <- Config.repo().get(Instance, step.instance_id),
             {:ok, model, definition} <- Definitions.model(instance.definition_id),
             {:ok, task} <- task(model, step.element_id),
             {:ok, worker} <- worker(task) do
            {:ok, new_job(step, definition, task), worker}
        else
            nil -> {:error, "the instance of step #{step.id} is gone"}
            {:error, reason} -> {:error, reason}
        end
    end

    @doc "Whether `step` continues by itself after a stop interrupted it."
    @spec resumable?(Step.t()) :: boolean()
    def resumable?(%Step{} = step) do
        case job(step) do
            {:ok, job, worker} -> Workers.resumable?(worker, job.headers)
            {:error, _reason} -> false
        end
    end

    @doc "The step `id`, or `nil`."
    @spec get(integer()) :: Step.t() | nil
    def get(id), do: Config.repo().get(Step, id)

    @doc "The step `id` (an integer or its text) of `tenant_id`, or `nil`."
    @spec get_for_tenant(String.t(), integer() | String.t()) :: Step.t() | nil
    def get_for_tenant(tenant_id, id) when is_binary(id) do
        case Integer.parse(id) do
            {id, ""} -> get_for_tenant(tenant_id, id)
            _not_an_id -> nil
        end
    end

    def get_for_tenant(tenant_id, id) when is_integer(id),
        do: Config.repo().get_by(Step, id: id, tenant_id: tenant_id)

    @doc "The steps of the instance, oldest first."
    @spec list(String.t()) :: [Step.t()]
    def list(instance_id) do
        query = Step |> where([s], s.instance_id == ^instance_id) |> order_by([s], asc: s.id)
        Config.repo().all(query)
    end

    @doc "The open step of the instance's task `element_id`, or `nil`."
    @spec open_step(String.t(), String.t()) :: Step.t() | nil
    def open_step(instance_id, element_id) do
        query =
            Step
            |> where([s], s.instance_id == ^instance_id and s.element_id == ^element_id)
            |> where([s], s.status in ^Step.open_statuses())
            |> order_by([s], desc: s.id)
            |> limit(1)

        Config.repo().one(query)
    end

    @doc """
    The oldest `:pending` steps that may run now, at most `count`: their
    backoff is over and their instance is active.
    """
    @spec runnable(non_neg_integer()) :: [Step.t()]
    def runnable(0), do: []

    def runnable(count) do
        now = DateTime.utc_now()

        query =
            from(s in Step,
                join: i in Instance,
                on: i.id == s.instance_id,
                where: s.status == :pending and i.status == :active,
                where: is_nil(s.available_at) or s.available_at <= ^now,
                order_by: [asc: s.id],
                limit: ^count
            )

        Config.repo().all(query)
    end

    @doc "Counts the steps by status: `%{pending: 2, running: 1, ...}`."
    @spec counts() :: %{optional(Step.status()) => non_neg_integer()}
    def counts do
        query =
            from(s in Step,
                where: s.status in [:pending, :running, :interrupted, :failed],
                group_by: s.status,
                select: {s.status, count(s.id)}
            )

        rows = Config.repo().all(query)
        Map.new(rows)
    end

    @doc "`step` starts to run on this node: the next attempt."
    @spec mark_running(Step.t()) :: Step.t()
    def mark_running(%Step{} = step) do
        update!(step,
            status: :running,
            attempt: step.attempt + 1,
            node: Config.get().node,
            started_at: DateTime.utc_now(),
            available_at: nil
        )
    end

    @doc "`step` is done with `output` (its worker's variables)."
    @spec complete(Step.t(), map()) :: Step.t()
    def complete(%Step{} = step, output) do
        update!(step,
            status: :completed,
            output: Variables.sanitize(output),
            error: nil,
            ended_at: DateTime.utc_now()
        )
    end

    @doc """
    `step` failed with `error`: `:pending` again after the backoff while it
    has retries left (`{:retry, step}`), else `:failed` (`{:failed, step}`).
    """
    @spec fail(Step.t(), String.t()) :: {:retry, Step.t()} | {:failed, Step.t()}
    def fail(%Step{} = step, error) do
        if step.attempt <= step.retries do
            available_at = DateTime.add(DateTime.utc_now(), Config.get().retry_backoff, :millisecond)
            {:retry, update!(step, status: :pending, error: error, available_at: available_at)}
        else
            {:failed, update!(step, status: :failed, error: error, ended_at: DateTime.utc_now())}
        end
    end

    @doc "An admin retries the failed or interrupted `step`: `:pending` with one more attempt."
    @spec retry(Step.t()) :: Step.t()
    def retry(%Step{} = step) do
        update!(step,
            status: :pending,
            retries: max(step.retries, step.attempt),
            available_at: nil,
            ended_at: nil
        )
    end

    @doc "`step` is pending again, without an attempt counted (it was interrupted and resumes)."
    @spec requeue(Step.t()) :: Step.t()
    def requeue(%Step{} = step),
        do: update!(step, status: :pending, attempt: max(step.attempt - 1, 0), available_at: nil)

    @doc "The steps of `ids` were running when the service stopped: `:interrupted`."
    @spec interrupt([integer()], String.t()) :: non_neg_integer()
    def interrupt([], _reason), do: 0

    def interrupt(ids, reason) do
        query = where(Step, [s], s.id in ^ids and s.status == :running)
        now = DateTime.utc_now()

        {count, _rows} =
            Config.repo().update_all(query,
                set: [status: :interrupted, error: reason, updated_at: now]
            )

        count
    end

    @doc """
    The steps this node left `:running` when it stopped without a drain (a
    kill, a crash): `:interrupted`, and returned.
    """
    @spec interrupt_orphans() :: [Step.t()]
    def interrupt_orphans do
        query = where(Step, [s], s.status == :running and s.node == ^Config.get().node)
        orphans = Config.repo().all(query)
        interrupt(Enum.map(orphans, & &1.id), "interrupted: the service stopped while it ran")
        Enum.map(orphans, &%{&1 | status: :interrupted})
    end

    @doc "The `:interrupted` steps of the active instances."
    @spec interrupted() :: [Step.t()]
    def interrupted do
        query =
            from(s in Step,
                join: i in Instance,
                on: i.id == s.instance_id,
                where: s.status == :interrupted and i.status in [:active, :incident],
                order_by: [asc: s.id]
            )

        Config.repo().all(query)
    end

    @doc "Cancels the open steps of the instance (it ended)."
    @spec cancel_open(String.t()) :: non_neg_integer()
    def cancel_open(instance_id) do
        query = where(Step, [s], s.instance_id == ^instance_id and s.status in ^Step.open_statuses())
        now = DateTime.utc_now()

        {count, _rows} =
            Config.repo().update_all(query, set: [status: :canceled, ended_at: now, updated_at: now])

        count
    end

    defp instance(%{"bpmn_instance_id" => id}) when is_binary(id) do
        case Config.repo().get(Instance, id) do
            %Instance{} = instance -> {:ok, instance}
            nil -> {:error, "no BPMN instance #{id}"}
        end
    end

    defp instance(_data), do: {:error, "the process data has no bpmn_instance_id"}

    defp task(model, element_id) do
        case Model.task(model, element_id || "") do
            %{kind: :service} = task -> {:ok, task}
            _not_a_service_task -> {:error, "#{inspect(element_id)} is no service task of the model"}
        end
    end

    defp worker(task) do
        case Workers.lookup(task.worker) do
            {:ok, worker} -> {:ok, worker}
            :error -> {:error, "no worker of type #{inspect(task.worker)} for #{task.id}"}
        end
    end

    defp begin(instance, definition, task, worker, data) do
        sync? = Map.get(task.headers, "async") == "false"

        step =
            Config.repo().insert!(%Step{
                instance_id: instance.id,
                tenant_id: instance.tenant_id,
                element_id: task.id,
                name: task.name,
                worker: task.worker,
                status: if(sync?, do: :running, else: :pending),
                retries: task.retries,
                input: Variables.sanitize(data),
                node: Config.get().node
            })

        if sync? do
            run_inline(step, definition, task, worker)
        else
            GenServer.cast(@runtime, {:dispatch, step.id})
            {:async, step.id}
        end
    end

    # In the engine: the attempts one after the other, without a backoff.
    defp run_inline(step, definition, task, worker) do
        step = mark_running(step)
        result = Workers.run(worker, new_job(step, definition, task))

        case result do
            {:ok, variables} ->
                complete(step, variables)
                {:ok, Variables.sanitize(variables)}

            {:bpmn_error, code, message} ->
                complete(step, %{"bpmn_error" => code, "bpmn_error_message" => message})
                result

            {:error, reason} ->
                case fail(step, reason) do
                    {:retry, step} -> run_inline(step, definition, task, worker)
                    {:failed, _step} -> result
                end
        end
    end

    defp new_job(step, %Definition{} = definition, task) do
        %Job{
            step_id: step.id,
            instance_id: step.instance_id,
            tenant_id: step.tenant_id,
            element_id: step.element_id,
            name: step.name,
            type: task.worker,
            headers: task.headers,
            variables: step.input || %{},
            attempt: max(step.attempt, 1),
            source: definition.source
        }
    end

    defp update!(step, changes) do
        changeset = Ecto.Changeset.change(step, changes)
        Config.repo().update!(changeset)
    end
end
