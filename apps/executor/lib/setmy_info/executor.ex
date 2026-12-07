defmodule SetmyInfo.Executor do
    @moduledoc """
    Runs external commands. The Elixir row of `java-exec`
    (`info.setmy.exec.Executor`), reshaped into an Elixir interface: one
    function call with keyword options instead of a mutable builder, tagged
    tuples instead of exceptions, `Task` instead of a result handler.

        {:ok, result} = SetmyInfo.Executor.run("git", ["status", "--short"], cd: "/srv/repo")
        result.output     #=> " M mix.exs\\n"

        # or raise SetmyInfo.Executor.ExecutionError on failure
        SetmyInfo.Executor.run!("make", ["rpms"], timeout: :timer.minutes(10))

        # non-blocking
        task = SetmyInfo.Executor.async("./long-job.sh", ["--all"])
        # ... other work ...
        {:ok, result} = SetmyInfo.Executor.await(task)

        # stream the output as it comes instead of collecting it
        SetmyInfo.Executor.run("ping", ["-c", "3", "localhost"], into: IO.stream())

    ## java-exec mapping

    | java-exec                                  | here                                          |
    |--------------------------------------------|-----------------------------------------------|
    | `new Executor().exec("prog", "a", "b")`    | `run("prog", ["a", "b"])`                     |
    | `setTimeout(seconds)`, default 60          | `timeout: milliseconds`, default `60_000`; `:infinity` |
    | `setWorkingDirectory(dir)`                 | `cd: dir`                                     |
    | `setProgramSuccessReturnValue(1)`          | `success_exit_codes: [1]` (a list: `[0, 1]` is possible) |
    | `nonBlocking().exec(...)` + `waitFor()`    | `async(...)` + `await(task)`                  |
    | `getExitValue()`                           | `result.exit_status` / `error.exit_status`    |
    | `ExecutionError` thrown                    | `{:error, %ExecutionError{reason: ...}}`, or raised by `run!/3` |
    | output discarded (TODO in Java)            | `result.output`, or streamed with `into:`     |
    | -                                          | `env:`, `stderr_to_stdout:`                   |

    ## Deliberate differences

    * **No shell, no re-parsing.** Java joined the parameters with spaces
      and parsed the line again (`CommandLine.parse`), so an argument with a
      space in it became two. Here `args` go to the program exactly as given:
      no word splitting, globbing, `$VAR` expansion or `|`. That is also why
      untrusted input in `args` cannot inject a second command. Want a shell?
      Say so: `run("sh", ["-c", "ls | wc -l"])`.
    * **A timeout kills the whole process group.** Each command runs in its
      own session (the BEAM starts port programs that way), and on timeout the
      group gets `SIGTERM`, then `SIGKILL` after `:kill_timeout` ms. Killing
      only the started process would leave its children (a `sleep` in a
      script) running and holding the output pipe open.
    * **Errors are values.** `run/3` and `await/2` return tagged tuples; only
      invalid *options* (a programming error) raise `ArgumentError`, and they
      raise in the caller, also for `async/3`.

    ## Options

    * `:timeout` - milliseconds, or `:infinity`. Default `60_000`.
    * `:cd` - working directory. A relative command path (`./build.sh`) is
      resolved against it, as it would be after a `cd` in a shell.
    * `:env` - map or list of `{name, value}`; `nil` value unsets the
      variable. Added to the VM's environment.
    * `:success_exit_codes` - accepted exit statuses, integer or list.
      Default `[0]`.
    * `:into` - a `Collectable` for the output, like `System.cmd/3`.
      Default `""` (the output as one binary).
    * `:stderr_to_stdout` - also capture stderr. Default `false`: stderr
      goes where the VM's stderr goes.
    * `:kill_timeout` - grace in milliseconds between `SIGTERM` and
      `SIGKILL` after a timeout. Default `5_000`.

    ## Platform

    Unix (Linux, macOS, BSD). The commands themselves run anywhere the BEAM
    runs; only the timeout kill uses `kill`, with a `taskkill /T /F` branch
    for Windows that is not covered by tests.
    """

    alias SetmyInfo.Executor.{ExecutionError, Result, Runner}

    @default_options [
        timeout: 60_000,
        cd: nil,
        env: [],
        success_exit_codes: [0],
        into: "",
        stderr_to_stdout: false,
        kill_timeout: 5_000
    ]

    @type option ::
            {:timeout, timeout()}
            | {:cd, Path.t() | nil}
            | {:env, Enumerable.t({String.t(), String.t() | nil})}
            | {:success_exit_codes, non_neg_integer() | [non_neg_integer()]}
            | {:into, Collectable.t()}
            | {:stderr_to_stdout, boolean()}
            | {:kill_timeout, non_neg_integer()}

    @type result :: {:ok, Result.t()} | {:error, ExecutionError.t()}

    @doc """
    Runs `command` with `args` and waits for it to finish.

    `command` is a program name looked up on `PATH` (`"git"`) or a path
    (`"./build.sh"`, `"/usr/bin/make"`). Returns `{:ok, %Result{}}` when the
    exit status is one of `:success_exit_codes`, otherwise
    `{:error, %ExecutionError{}}`.
    """
    @spec run(String.t() | nil, [String.t()], [option()]) :: result()
    def run(command, args \\ [], opts \\ []) do
        options = validate!(args, opts)
        Runner.run(command, args, options)
    end

    @doc "`run/3`, but returns the `Result` and raises `ExecutionError` on failure."
    @spec run!(String.t() | nil, [String.t()], [option()]) :: Result.t()
    def run!(command, args \\ [], opts \\ []) do
        command |> run(args, opts) |> unwrap!()
    end

    @doc """
    Starts `command` in a `Task` and returns at once. Collect the outcome with
    `await/2` (or `Task.await/2` / `Task.yield/2`: the task's value is the
    same tagged tuple `run/3` returns).

    The task is linked to the caller, like every `Task.async/1`. Options are
    validated before the task starts, so an invalid one raises here.
    """
    @spec async(String.t() | nil, [String.t()], [option()]) :: Task.t()
    def async(command, args \\ [], opts \\ []) do
        options = validate!(args, opts)
        Task.async(fn -> Runner.run(command, args, options) end)
    end

    @doc """
    Waits for a task started by `async/3`. `timeout` defaults to `:infinity`,
    because the command's own `:timeout` already bounds it.
    """
    @spec await(Task.t(), timeout()) :: result()
    def await(%Task{} = task, timeout \\ :infinity), do: Task.await(task, timeout)

    @doc "`await/2`, but returns the `Result` and raises `ExecutionError` on failure."
    @spec await!(Task.t(), timeout()) :: Result.t()
    def await!(%Task{} = task, timeout \\ :infinity), do: task |> await(timeout) |> unwrap!()

    defp unwrap!({:ok, result}), do: result
    defp unwrap!({:error, error}), do: raise(error)

    defp validate!(args, opts) do
        unless is_list(args) and Enum.all?(args, &is_binary/1) do
            raise ArgumentError, "args must be a list of strings, got: #{inspect(args)}"
        end

        options = Keyword.validate!(opts, @default_options)

        options
        |> Keyword.update!(:success_exit_codes, &exit_codes!/1)
        |> Keyword.update!(:env, &env!/1)
        |> tap(&check_types!/1)
    end

    defp exit_codes!(code) when is_integer(code) and code >= 0, do: [code]

    defp exit_codes!(codes) when is_list(codes) and codes != [] do
        if Enum.all?(codes, &(is_integer(&1) and &1 >= 0)),
            do: codes,
            else:
                raise(
                    ArgumentError,
                    "success_exit_codes must be non-negative integers, got: #{inspect(codes)}"
                )
    end

    defp exit_codes!(other),
        do:
            raise(
                ArgumentError,
                "success_exit_codes must be an integer or a non-empty list, got: #{inspect(other)}"
            )

    defp env!(env) do
        Enum.map(env, fn
            {name, value} when is_binary(name) and (is_binary(value) or is_nil(value)) ->
                {name, value}

            other ->
                raise ArgumentError,
                      "env entries must be {String.t(), String.t() | nil}, got: #{inspect(other)}"
        end)
    end

    defp check_types!(options) do
        check!(
            options,
            :timeout,
            &(&1 == :infinity or (is_integer(&1) and &1 > 0)),
            "a positive integer or :infinity"
        )

        check!(options, :cd, &(is_nil(&1) or is_binary(&1)), "a path string or nil")
        check!(options, :stderr_to_stdout, &is_boolean/1, "a boolean")
        check!(options, :kill_timeout, &(is_integer(&1) and &1 >= 0), "a non-negative integer")
    end

    defp check!(options, key, valid?, wanted) do
        value = Keyword.fetch!(options, key)

        unless valid?.(value),
            do: raise(ArgumentError, "#{key} must be #{wanted}, got: #{inspect(value)}")
    end
end
