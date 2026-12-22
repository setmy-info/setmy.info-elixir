defmodule SetmyInfo.Bpmn.WorkersTest do
    use ExUnit.Case, async: false

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.Bpmn.Workers
    alias SetmyInfo.Bpmn.Workers.Cli

    defmodule Answers do
        @moduledoc false
        @behaviour SetmyInfo.Bpmn.Worker

        def execute(%{headers: %{"answer" => "ok"}}), do: {:ok, %{"done" => true}}
        def execute(%{headers: %{"answer" => "error"}}), do: {:error, :broken}
        def execute(%{headers: %{"answer" => "bpmn"}}), do: {:bpmn_error, :E1, "rejected"}
        def execute(%{headers: %{"answer" => "raise"}}), do: raise("boom")
        def execute(%{headers: %{"answer" => "exit"}}), do: exit(:gone)
        def execute(_job), do: :something_else

        def resumable?, do: true
    end

    setup do
        Config.put(repo: __MODULE__, workers: %{"answers" => Answers})
        :ok
    end

    defp job(answer) do
        %Job{
            step_id: 1,
            instance_id: "i",
            tenant_id: "t1",
            element_id: "Task",
            type: "answers",
            headers: %{"answer" => answer}
        }
    end

    test "the built-in and the configured workers" do
        assert Workers.lookup("cli") == {:ok, Cli}
        assert Workers.lookup("answers") == {:ok, Answers}
        assert Workers.lookup("none") == :error
        assert Workers.lookup(nil) == :error
        assert Workers.resumable?(Answers, %{})
    end

    test "every answer of a worker is a result" do
        assert Workers.run(Answers, job("ok")) == {:ok, %{"done" => true}}
        assert Workers.run(Answers, job("error")) == {:error, ":broken"}
        assert Workers.run(Answers, job("bpmn")) == {:bpmn_error, ":E1", "rejected"}

        assert {:error, "SetmyInfo.Bpmn.WorkersTest.Answers raised: boom"} =
                 Workers.run(Answers, job("raise"))

        assert {:error, _exited} = Workers.run(Answers, job("exit"))
        assert {:error, _answered} = Workers.run(Answers, job("other"))
    end

    test "the settings need a repository and keep the node" do
        assert Config.repo() == __MODULE__
        assert is_binary(Config.get().node)
        assert_raise ArgumentError, fn -> Config.put(%Config{}) end
    end
end
