defmodule SetmyInfo.Bpmn.Workers.CliTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Bpmn.Workers
    alias SetmyInfo.Bpmn.Workers.Cli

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
    end
end
