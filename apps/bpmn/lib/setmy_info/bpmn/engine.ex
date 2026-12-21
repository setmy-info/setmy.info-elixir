defmodule SetmyInfo.Bpmn.Engine do
    @moduledoc """
    The only module that calls Rodar (`rodar`, the BPMN 2.0 executor on the
    BEAM): loading and registering a definition, starting, continuing,
    saving and loading an instance. Everything above it - the persisted
    states, steps, tasks, tenants, the drain - is this library's own, so a
    change in Rodar's API is a change here only.

    An instance runs as a `Rodar.Process` under `Rodar.ProcessSupervisor`
    with its data in a `Rodar.Context`. It waits (Rodar's `:suspended`) at
    a user task and at a service task, whose handler
    (`SetmyInfo.Bpmn.Engine.ServiceHandler`) hands the work to a worker and
    parks the token (`{:async, step_id}`) until the worker's result is given
    back (`complete_service_task/3`). At every wait Rodar saves the
    instance's snapshot (`auto_dehydrate`) into `bpmn_snapshots`
    (`SetmyInfo.Bpmn.Persistence.SnapshotStore`); `load/1` brings it back
    after a restart.
    """

    alias Rodar.Context
    alias Rodar.Engine.Diagram
    alias Rodar.Process, as: RodarProcess
    alias Rodar.Registry, as: RodarRegistry
    alias Rodar.Workflow
    alias SetmyInfo.Bpmn.Engine.ServiceHandler

    @type status :: :created | :running | :suspended | :completed | :terminated | :error

    @doc """
    The executable process of `xml`, with `ServiceHandler` as the handler of
    the service tasks `service_task_ids`: `{:ok, process}` to `register/2`,
    or `{:error, reason}` when Rodar cannot read it.
    """
    @spec parse(String.t(), [String.t()]) :: {:ok, tuple()} | {:error, String.t()}
    def parse(xml, service_task_ids) do
        handler_map = Map.new(service_task_ids, &{&1, ServiceHandler})
        diagram = Diagram.load(xml, handler_map: handler_map, discover_handlers: false)

        case Map.get(diagram, :processes) do
            [{:bpmn_process, _attrs, _elements} = process | _others] -> {:ok, process}
            _none -> {:error, "the BPMN XML has no executable process"}
        end
    rescue
        error -> {:error, "Rodar cannot load the BPMN XML: #{Exception.message(error)}"}
    catch
        # erlsom, Rodar's XML parser, throws on malformed XML.
        kind, reason when kind in [:exit, :throw] ->
            {:error, "Rodar cannot load the BPMN XML: #{inspect(reason, limit: 5)}"}
    end

    @doc "Registers `process` under `key` for `start/2` and `load/1`."
    @spec register(String.t(), tuple()) :: :ok
    def register(key, process), do: RodarRegistry.register(key, process)

    @doc """
    Creates an instance of the registered `key` with `data` as its process
    data, not yet running: `{:ok, pid, engine_id}`. `activate/1` runs it.
    """
    @spec start(String.t(), map()) :: {:ok, pid(), String.t()} | {:error, String.t()}
    def start(key, data) do
        case DynamicSupervisor.start_child(Rodar.ProcessSupervisor, {RodarProcess, {key, %{}}}) do
            {:ok, pid} ->
                context = RodarProcess.get_context(pid)
                Enum.each(data, fn {name, value} -> Context.put_data(context, name, value) end)
                {:ok, pid, RodarProcess.instance_id(pid)}

            other ->
                {:error, "Rodar cannot start #{key}: #{inspect(other, limit: 5)}"}
        end
    end

    @doc "Runs a created instance from its start event, until its first wait or its end."
    @spec activate(pid()) :: :ok | {:error, String.t()}
    def activate(pid) do
        case RodarProcess.activate(pid) do
            :ok -> :ok
            {:error, reason} -> {:error, text(reason)}
        end
    catch
        :exit, reason -> {:error, "the engine did not answer: #{inspect(reason, limit: 5)}"}
    end

    @doc "The status of the instance, Rodar's: waiting is `:suspended`."
    @spec status(pid()) :: status()
    def status(pid), do: Workflow.process_status(pid)

    @doc "The process data of the instance."
    @spec data(pid()) :: map()
    def data(pid), do: Workflow.process_data(pid)

    @doc "The ids of the user tasks the instance waits at."
    @spec waiting_user_tasks(pid()) :: [String.t()]
    def waiting_user_tasks(pid) do
        context = RodarProcess.get_context(pid)
        nodes = Context.get(context, :nodes)
        process = Context.get(context, :process)

        if is_map(nodes) and is_map(process) do
            for {id, %{active: true}} <- nodes,
                is_binary(id),
                match?({:bpmn_activity_task_user, _attrs}, Map.get(process, id)),
                do: id
        else
            []
        end
    end

    @doc "Completes the user task `element_id` with `variables` and runs on to the next wait."
    @spec complete_user_task(pid(), String.t(), map()) :: :ok | {:error, String.t()}
    def complete_user_task(pid, element_id, variables) do
        pid |> Workflow.resume_user_task(element_id, variables) |> outcome()
    catch
        :exit, reason -> {:error, "the engine did not answer: #{inspect(reason, limit: 5)}"}
    end

    @doc "Gives the worker's `variables` to the parked service task `element_id` and runs on."
    @spec complete_service_task(pid(), String.t(), map()) :: :ok | {:error, String.t()}
    def complete_service_task(pid, element_id, variables) do
        pid |> Workflow.complete_async_service(element_id, variables) |> outcome()
    catch
        :exit, reason -> {:error, "the engine did not answer: #{inspect(reason, limit: 5)}"}
    end

    @doc "Saves the instance's snapshot now (a stop); `:ok` or `{:error, reason}`."
    @spec save(pid()) :: :ok | {:error, String.t()}
    def save(pid) do
        case RodarProcess.dehydrate(pid) do
            {:ok, _instance_id} -> :ok
            {:error, reason} -> {:error, text(reason)}
        end
    end

    @doc """
    Loads the instance `engine_id` from its snapshot (its definition must be
    registered) and lets it go on waiting where it was: `{:ok, pid}`.
    """
    @spec load(String.t()) :: {:ok, pid()} | {:error, String.t()}
    def load(engine_id) do
        case RodarProcess.rehydrate(engine_id) do
            {:ok, pid} ->
                # A loaded instance comes back :suspended; resume/1 makes it take events again.
                _resumed = RodarProcess.resume(pid)
                {:ok, pid}

            {:error, reason} ->
                {:error, "Rodar cannot load #{engine_id}: #{text(reason)}"}
        end
    catch
        :exit, reason -> {:error, "Rodar cannot load #{engine_id}: #{inspect(reason, limit: 5)}"}
    end

    @doc "Ends the instance and its context."
    @spec stop(pid()) :: :ok
    def stop(pid) do
        RodarProcess.terminate(pid)
    catch
        :exit, _already_gone -> :ok
    end

    defp outcome({:error, reason}), do: {:error, text(reason)}
    defp outcome({:fatal, reason}), do: {:error, text(reason)}
    defp outcome(_done_or_waiting), do: :ok

    defp text(reason) when is_binary(reason), do: reason
    defp text(reason), do: inspect(reason, limit: 10)
end
