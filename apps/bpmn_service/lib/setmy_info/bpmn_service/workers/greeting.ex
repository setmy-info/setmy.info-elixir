defmodule SetmyInfo.BpmnService.Workers.Greeting do
    @moduledoc """
    An Elixir worker, the example of one (`SetmyInfo.Bpmn.Worker`): the
    service task type `greeting` of `priv/bpmn/approval.bpmn`. It reads the
    variable `name` and the header `greeting`, and answers the variable
    `greeting`. Registered in `SetmyInfo.BpmnService.Application`.
    """

    @behaviour SetmyInfo.Bpmn.Worker

    alias SetmyInfo.Bpmn.Job

    @impl SetmyInfo.Bpmn.Worker
    def execute(%Job{} = job) do
        name =
            case job.variables["name"] do
                name when is_binary(name) and name != "" -> String.slice(name, 0, 100)
                _absent -> "World"
            end

        {:ok, %{"greeting" => "#{Job.header(job, "greeting", "Hello")}, #{name}!"}}
    end
end
