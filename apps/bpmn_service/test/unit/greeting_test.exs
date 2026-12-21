defmodule SetmyInfo.BpmnService.Workers.GreetingTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.BpmnService.Workers.Greeting

    test "greets the name variable with the greeting header" do
        job = job(%{"greeting" => "Tere"}, %{"name" => "Mari"})
        assert Greeting.execute(job) == {:ok, %{"greeting" => "Tere, Mari!"}}
    end

    test "greets the world without a name" do
        assert Greeting.execute(job(%{}, %{})) == {:ok, %{"greeting" => "Hello, World!"}}
    end

    defp job(headers, variables) do
        %Job{
            step_id: 1,
            instance_id: "00000000-0000-0000-0000-000000000001",
            tenant_id: "t1",
            element_id: "Greet",
            type: "greeting",
            headers: headers,
            variables: variables
        }
    end
end
