defmodule SetmyInfo.Bpmn.Supervisor do
    @moduledoc """
    The engine's processes: the task supervisor the workers run under and
    the runtime (`SetmyInfo.Bpmn.Runtime`). `:one_for_all`: a runtime that
    restarts takes the running workers with it, and its start finds their
    steps `:running` on this node and interrupts them, so no result is lost
    silently. Started by the service, after its repository, normally through
    `SetmyInfo.BpmnStarter.child_specs/3`; `SetmyInfo.Bpmn.Config` must be
    set before.
    """

    use Supervisor

    alias SetmyInfo.Bpmn.Runtime

    @doc "Starts the engine's processes."
    @spec start_link(keyword()) :: Supervisor.on_start()
    def start_link(opts \\ []), do: Supervisor.start_link(__MODULE__, opts, name: __MODULE__)

    @impl Supervisor
    def init(_opts) do
        children = [
            {Task.Supervisor, name: Runtime.task_supervisor()},
            Runtime
        ]

        Supervisor.init(children, strategy: :one_for_all)
    end
end
