defmodule SetmyInfo.Bpmn.EngineTest do
    use ExUnit.Case, async: false

    alias Rodar.Persistence.Adapter.ETS
    alias SetmyInfo.Bpmn.Engine

    # A user task only: no service task, so no step and no database.
    @xml """
    <?xml version="1.0" encoding="UTF-8"?>
    <bpmn:definitions xmlns:bpmn="http://www.omg.org/spec/BPMN/20100524/MODEL" id="d" targetNamespace="t">
      <bpmn:process id="review" isExecutable="true">
        <bpmn:startEvent id="Start"><bpmn:outgoing>F1</bpmn:outgoing></bpmn:startEvent>
        <bpmn:sequenceFlow id="F1" sourceRef="Start" targetRef="Review"/>
        <bpmn:userTask id="Review" name="Review">
          <bpmn:incoming>F1</bpmn:incoming><bpmn:outgoing>F2</bpmn:outgoing>
        </bpmn:userTask>
        <bpmn:sequenceFlow id="F2" sourceRef="Review" targetRef="End"/>
        <bpmn:endEvent id="End"><bpmn:incoming>F2</bpmn:incoming></bpmn:endEvent>
      </bpmn:process>
    </bpmn:definitions>
    """

    setup do
        # Not started by Mix where the tiers run together (`--no-start`: test.all, coverage).
        {:ok, _apps} = Application.ensure_all_started(:rodar)

        # Rodar's own in-memory adapter instead of the engine's PostgreSQL store.
        previous = Application.get_env(:rodar, :persistence)
        Application.put_env(:rodar, :persistence, adapter: ETS, auto_dehydrate: false)
        start_supervised!(ETS)
        on_exit(fn -> Application.put_env(:rodar, :persistence, previous) end)

        key = "engine-test-#{System.unique_integer([:positive])}"
        {:ok, process} = Engine.parse(@xml, [])
        :ok = Engine.register(key, process)
        %{key: key}
    end

    test "runs to the user task, waits, and ends when it is completed", %{key: key} do
        assert {:ok, pid, engine_id} = Engine.start(key, %{"name" => "Ann"})
        assert is_binary(engine_id)
        assert Engine.activate(pid) == :ok

        assert Engine.status(pid) == :suspended
        assert Engine.waiting_user_tasks(pid) == ["Review"]
        assert Engine.data(pid)["name"] == "Ann"

        assert Engine.complete_user_task(pid, "Review", %{"approved" => true}) == :ok
        assert Engine.status(pid) == :completed
        assert Engine.waiting_user_tasks(pid) == []
        assert Engine.stop(pid) == :ok
    end

    test "a saved instance is loaded again, waiting where it was", %{key: key} do
        {:ok, pid, engine_id} = Engine.start(key, %{})
        :ok = Engine.activate(pid)
        assert Engine.save(pid) == :ok
        Engine.stop(pid)

        assert {:ok, loaded} = Engine.load(engine_id)
        assert Engine.waiting_user_tasks(loaded) == ["Review"]
        Engine.stop(loaded)
    end

    test "what Rodar cannot read or find is an error" do
        assert {:error, _reason} = Engine.parse("<not-bpmn/>", [])
        assert {:error, _reason} = Engine.parse("not xml", [])
        assert {:error, _reason} = Engine.load("no-such-instance")
        assert {:error, _reason} = Engine.start("no-such-definition", %{})
        assert Engine.stop(spawn(fn -> :ok end)) == :ok
    end
end
