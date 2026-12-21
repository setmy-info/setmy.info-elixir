defmodule SetmyInfo.Bpmn.SchemaTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Step
    alias SetmyInfo.Bpmn.Schema.Task

    @at ~U[2026-12-21 10:00:00.000000Z]

    test "a definition's view, with its XML on request" do
        definition = %Definition{id: 1, key: "order", version: 2, xml: "<xml/>", inserted_at: @at}

        view = Definition.to_view(definition)
        assert %{id: 1, key: "order", name: "order", version: 2, shared: true} = view
        refute Map.has_key?(view, :xml)
        assert Definition.to_view(definition, xml: true).xml == "<xml/>"
    end

    test "an instance's view hides the engine's variables" do
        instance = %Instance{
            id: "i1",
            status: :active,
            variables: %{"a" => 1, "bpmn_instance_id" => "i1"},
            started_at: @at
        }

        assert %{id: "i1", status: :active, variables: %{"a" => 1}, endedAt: nil} =
                   Instance.to_view(instance)
        assert Instance.public_variables(nil) == %{}
        assert :completed in Instance.statuses()
        assert Instance.final?(:terminated)
        refute Instance.final?(instance)
    end

    test "a step's and a task's view" do
        assert %{id: 5, name: "Run", status: :failed} =
                   Step.to_view(%Step{id: 5, element_id: "Run", status: :failed, started_at: @at})

        assert :interrupted in Step.open_statuses()

        task = %Task{
            id: "t1",
            element_id: "Review",
            status: :open,
            candidate_roles: ["user"],
            inserted_at: @at,
            instance: %Instance{definition_key: "order", business_key: "B-1", status: :active}
        }

        assert %{name: "Review", definitionKey: "order", businessKey: "B-1", createdAt: _at} =
                   Task.to_view(task)

        refute Map.has_key?(Task.to_view(%{task | instance: nil}), :definitionKey)
    end
end
