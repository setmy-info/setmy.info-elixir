defmodule SetmyInfo.ExampleService.CliTest do
    @moduledoc """
    Unit tier: the CLI entry point's argument handling and exit statuses, with its
    output captured. `--health` against a running service is in the e2e tier.
    """

    use ExUnit.Case, async: true

    import ExUnit.CaptureIO

    alias SetmyInfo.ExampleService.Cli

    test "--version prints the version of the app" do
        version = to_string(Application.spec(:example_service, :vsn))
        assert capture_io(fn -> assert Cli.main(["--version"]) == 0 end) == version <> "\n"
    end

    test "--health exits 1 where nothing answers" do
        # Port 1 of this machine: no service listens there.
        url = "http://127.0.0.1:1/actuator/health"

        assert capture_io(:stderr, fn -> assert Cli.main(["--health", url]) == 1 end) =~
                 "does not answer"
    end

    test "--help prints the usage on stdout" do
        assert capture_io(fn -> assert Cli.main(["--help"]) == 0 end) =~ "Usage: smi-example-service"
    end

    test "an unknown argument prints the usage on stderr and exits 2" do
        assert capture_io(:stderr, fn -> assert Cli.main(["--nope"]) == 2 end) =~ "Usage:"
        assert capture_io(:stderr, fn -> assert Cli.main([]) == 2 end) =~ "Usage:"
    end
end
