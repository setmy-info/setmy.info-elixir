defmodule SetmyInfo.ExampleService.Cli do
    @moduledoc """
    Command line entry point of `example_service` - the worked example of how a
    CLI tool is installed.

    An example, not installed: it is run by `src/main/sh/bin/smi-example-service`, a short
    shell script that sets up the PATH and the code path and runs the
    installed `elixir` with `-e 'System.halt(SetmyInfo.ExampleService.Cli.main(System.argv()))'`.
    A new CLI tool is the same two things: a module with a `main/1` and a
    script naming it (see `src/main/sh/bin/`).

    `main/1` returns the exit status; the script halts the VM with it. No app is
    started: a command starts what it needs itself.
    """

    @health_url "http://127.0.0.1:8141/actuator/health"

    @usage """
    Usage: smi-example-service --health [URL] | --version | --help

      --health [URL]  ask a running service for its health, exit status 1 when it is not up;
                      URL is #{@health_url} by default
      --version       print the version
      --help          print this help
    """

    @doc """
    Runs the command for `argv` and returns its exit status: 0 on success, 1
    when the service is not healthy, 2 on an unknown argument.
    """
    @spec main([String.t()]) :: non_neg_integer()
    def main(argv) do
        case argv do
            ["--health"] ->
                health(@health_url)

            ["--health", url] ->
                health(url)

            ["--version"] ->
                _loaded = Application.load(:example_service)
                IO.puts(to_string(Application.spec(:example_service, :vsn)))
                0

            ["--help"] ->
                IO.write(@usage)
                0

            _ ->
                IO.write(:stderr, @usage)
                2
        end
    end

    defp health(url) do
        {:ok, _apps} = Application.ensure_all_started(:inets)
        request = {String.to_charlist(url), []}

        case :httpc.request(:get, request, [timeout: 5_000], body_format: :binary) do
            {:ok, {{_version, 200, _reason}, _headers, body}} ->
                IO.puts(body)
                0

            {:ok, {{_version, status, _reason}, _headers, body}} ->
                IO.puts(:stderr, "#{url} answers #{status}: #{body}")
                1

            {:error, reason} ->
                IO.puts(:stderr, "#{url} does not answer: #{inspect(reason)}")
                1
        end
    end
end
