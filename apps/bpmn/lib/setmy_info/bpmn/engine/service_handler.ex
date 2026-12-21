defmodule SetmyInfo.Bpmn.Engine.ServiceHandler do
    @moduledoc """
    Rodar's handler of every service task of a deployed definition
    (`SetmyInfo.Bpmn.Engine.parse/2` names it in the diagram's handler map).
    Rodar calls it, in the engine, when a token reaches the task; the step
    and its worker are `SetmyInfo.Bpmn.Steps.reach/2`.
    """

    @behaviour Rodar.Activity.Task.Service.Handler

    alias SetmyInfo.Bpmn.Steps

    @impl Rodar.Activity.Task.Service.Handler
    def execute(attrs, data), do: Steps.reach(element_id(attrs), data)

    defp element_id(%{id: id}) when is_binary(id), do: id
    defp element_id(_attrs), do: nil
end
