defmodule SetmyInfo.Bpmn.Workers.CliTest do
    use ExUnit.Case, async: false

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.Bpmn.Workers
    alias SetmyInfo.Bpmn.Workers.Cli

    setup do
        Config.put(
            repo: __MODULE__,
            cli_allowed_commands: ["echo", "cat", "printenv", "sh"],
            cli_timeout: 10_000
        )
        :ok
    end

    defp job(headers, variables \\ %{}, source \\ :file) do
        %Job{
            step_id: 1,
            instance_id: "00000000-0000-0000-0000-000000000001",
            tenant_id: "t1",
            element_id: "Run",
            type: "cli",
            headers: headers,
            variables: variables,
            source: source
        }
    end

    test "allows listed commands and prefixes, never a path" do
        patterns = ["git", "smi-*"]

        assert Cli.allowed?("git", patterns)
        assert Cli.allowed?("smi-report", patterns)
        refute Cli.allowed?("gitk", patterns)
        refute Cli.allowed?("rm", patterns)
        refute Cli.allowed?("smi-../../bin/sh", patterns)
        refute Cli.allowed?("git", [])
    end

    test "the resumable header decides over the worker" do
        assert Workers.resumable?(Cli, %{"resumable" => "true"})
        refute Workers.resumable?(Cli, %{"resumable" => "false"})
        refute Workers.resumable?(Cli, %{})
    end

    test "runs the command with its arguments, each filled in" do
        headers = %{
            "command" => "echo",
            "args" => ~s(["Hello", "${name}"]),
            "outputVariable" => "said"
        }

        assert Cli.execute(job(headers, %{"name" => "Ann Lee"})) ==
                   {:ok, %{"said" => "Hello Ann Lee\n", "Run_exit_status" => 0}}

        assert {:ok, %{"Run_output" => "a b c\n"}} =
                   Cli.execute(job(%{"command" => "echo", "args" => ~s(a "b" c)}))
    end

    test "gives environment variables and an input file" do
        env = %{
            "command" => "printenv",
            "args" => ~s(["GREETING"]),
            "env" => ~s({"GREETING": "Tere ${name}"})
        }
        assert {:ok, %{"Run_output" => "Tere Mari\n"}} = Cli.execute(job(env, %{"name" => "Mari"}))

        input = %{"command" => "cat", "args" => ~s(["${inputFile}"]), "inputVariable" => "order"}
        order = %{"order" => %{"id" => 7}}
        assert {:ok, %{"Run_output" => ~s({"id":7})}} = Cli.execute(job(input, order))

        text = %{"command" => "cat", "args" => ~s(["${inputFile}"]), "input" => "plain ${name}"}
        assert {:ok, %{"Run_output" => "plain Ann"}} = Cli.execute(job(text, %{"name" => "Ann"}))
    end

    test "an exit status not accepted is an error, an accepted one is not" do
        failing = %{"command" => "sh", "args" => ~s(["-c", "echo broken; exit 3"])}
        assert {:error, reason} = Cli.execute(job(failing))
        assert reason =~ "broken"

        assert {:ok, %{"Run_exit_status" => 3}} =
                   Cli.execute(job(Map.put(failing, "successExitCodes", "0, 3")))
    end

    test "refuses what may not run or is wrong" do
        assert {:error, _missing} = Cli.execute(job(%{}))
        assert {:error, "Run: rm is not in" <> _rest} = Cli.execute(job(%{"command" => "rm"}))
        assert {:error, _api} = Cli.execute(job(%{"command" => "echo"}, %{}, :api))
        assert {:error, _timeout} = Cli.execute(job(%{"command" => "echo", "timeout" => "soon"}))
        assert {:error, _codes} = Cli.execute(job(%{"command" => "echo", "successExitCodes" => "x"}))
        assert {:error, _env} = Cli.execute(job(%{"command" => "echo", "env" => "[1]"}))
        assert {:error, _args} = Cli.execute(job(%{"command" => "echo", "args" => "[1]"}))
        no_input = %{"command" => "cat", "inputVariable" => "nothing"}
        assert {:error, _input} = Cli.execute(job(no_input))
    end

    test "a deployed definition runs commands when apiDefinitions is on" do
        Config.put(repo: __MODULE__, cli_allowed_commands: ["echo"], cli_api_definitions: true)
        assert {:ok, %{"Run_exit_status" => 0}} = Cli.execute(job(%{"command" => "echo"}, %{}, :api))
    end
end
