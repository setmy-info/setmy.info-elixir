defmodule SetmyInfo.Bpmn.Workers.Cli do
    @moduledoc """
    The `cli` worker: runs a command on the service's machine with
    `SetmyInfo.Executor` (no shell: the arguments go to the program as they
    are, a variable cannot inject a second command) and waits until it ends.
    Any command-line tool - `git`, `make`, the `smi-*` scripts, whatever the
    machine has - is a BPMN service task without Elixir code:

        <bpmn:serviceTask id="Render" name="Render the report">
          <bpmn:extensionElements>
            <zeebe:taskDefinition type="cli" retries="2"/>
            <zeebe:taskHeaders>
              <zeebe:header key="command" value="smi-report-render"/>
              <zeebe:header key="args" value="[&quot;--input&quot;, &quot;${inputFile}&quot;, &quot;--id&quot;, &quot;${orderId}&quot;]"/>
              <zeebe:header key="inputVariable" value="reportData"/>
              <zeebe:header key="timeout" value="120000"/>
            </zeebe:taskHeaders>
          </bpmn:extensionElements>
        </bpmn:serviceTask>

    | Header             | Meaning                                                        | Default |
    |--------------------|----------------------------------------------------------------|---------|
    | `command`          | the program, a name on `PATH` or a path                        | required |
    | `args`             | a JSON array of strings, or words split as a shell would (quotes kept together, nothing expanded) | none |
    | `env`              | a JSON object of environment variables                         | none |
    | `cd`               | the working directory                                          | the service's |
    | `timeout`          | ms; the whole process group is killed after it                 | `smi.bpmn.cli.timeout` |
    | `successExitCodes` | accepted exit statuses, `0,1`                                  | `0` |
    | `input`            | text written to a file whose path is `${inputFile}`            | none |
    | `inputVariable`    | the variable written to that file (a map or list as JSON)      | none |
    | `outputVariable`   | the variable the output goes into (stdout and stderr, at most 64 KB) | `<taskId>_output` |

    Every header value is a template of the variables (`${order.id}`,
    `SetmyInfo.Bpmn.Variables.render/2`), filled in per argument, so a value
    with spaces stays one argument. The exit status goes into
    `<taskId>_exit_status`. The input file is readable by the service user
    only and removed when the command ends.

    A step that was running when the service stopped waits for an admin's
    retry; with the header `resumable` `"true"` it runs again by itself at
    the next start - for commands that are safe to repeat (an idempotent
    script). The step waits as long as the command runs, up to `timeout`:
    a command that itself waits for something long is a long step, which
    blocks nothing else.

    ## What may run

    Only the commands of `smi.bpmn.cli.allowedCommands` (`git`, `smi-*`
    for a prefix; none by default), and only for the definitions of the
    service's own files - a tenant's deployed definition runs no command
    unless `smi.bpmn.cli.apiDefinitions` is `true`. The command runs as the
    service user, with its rights: give that user no more than the tasks need.
    """

    @behaviour SetmyInfo.Bpmn.Worker

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.Bpmn.Variables
    alias SetmyInfo.Executor
    alias SetmyInfo.Executor.ExecutionError

    @max_output 65_536

    @impl SetmyInfo.Bpmn.Worker
    def execute(%Job{} = job) do
        with {:ok, command} <- required(job, "command"),
             {:ok, input} <- input(job) do
            with_file(job, input, &run(%{job | variables: &1}, command))
        end
    end

    defp run(job, command) do
        with {:ok, args} <- args(job),
             {:ok, env} <- env(job),
             {:ok, timeout} <- integer(job, "timeout", Config.get().cli_timeout),
             {:ok, codes} <- exit_codes(job),
             {:ok, status, output} <-
                 run_command(job, command, args,
                     env: env,
                     cd: Job.header(job, "cd"),
                     timeout: timeout,
                     success_exit_codes: codes
                 ) do
            output_variable = Job.header(job, "outputVariable", "#{job.element_id}_output")
            {:ok, %{output_variable => output, "#{job.element_id}_exit_status" => status}}
        end
    end

    @doc """
    Runs `command` with `args` for `job` when it may run (see "What may run"):
    `{:ok, exit_status, output}` or `{:error, reason}` with the end of the
    output. `opts` are those of `SetmyInfo.Executor.run/3`; stderr goes into
    the output. For a service's own workers that run commands under the same rules.
    """
    @spec run_command(Job.t(), String.t(), [String.t()], keyword()) ::
            {:ok, non_neg_integer(), String.t()} | {:error, String.t()}
    def run_command(%Job{} = job, command, args, opts \\ []) do
        opts =
            opts
            |> Keyword.reject(fn {_key, value} -> is_nil(value) end)
            |> Keyword.put(:stderr_to_stdout, true)
            |> Keyword.put_new(:timeout, Config.get().cli_timeout)

        with :ok <- allowed(job, command) do
            case Executor.run(command, args, opts) do
                {:ok, result} ->
                    {:ok, result.exit_status, limit(result.output)}

                {:error, %ExecutionError{} = error} ->
                    {:error, String.trim("#{error.message} #{tail(error.output)}")}
            end
        end
    end

    @doc """
    Calls `fun` with the variables of `job` plus `"inputFile"`, the path of a
    file holding `content`, readable by the service user only, removed after
    `fun`. Without content (`nil`) no file: `fun` gets the variables as they are.
    """
    @spec with_file(Job.t(), String.t() | nil, (map() -> result)) :: result when result: term()
    def with_file(%Job{} = job, nil, fun), do: fun.(job.variables)

    def with_file(%Job{} = job, content, fun) do
        name = "bpmn-step-#{job.step_id}-#{System.unique_integer([:positive])}.input"
        path = Path.join(System.tmp_dir!(), name)

        try do
            write_private!(path, content)
            fun.(Map.put(job.variables, "inputFile", path))
        after
            File.rm(path)
        end
    end

    @doc "Whether `command` matches one of `patterns` (`git`, or `smi-*` for a prefix)."
    @spec allowed?(String.t(), [String.t()]) :: boolean()
    def allowed?(command, patterns) do
        Enum.any?(patterns, fn pattern ->
            case String.split_at(pattern, -1) do
                {prefix, "*"} -> String.starts_with?(command, prefix) and not path?(command)
                _exact -> command == pattern
            end
        end)
    end

    @doc "The header `name` of `job`, filled in; `{:error, reason}` when it is missing or empty."
    @spec required(Job.t(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
    def required(%Job{} = job, name) do
        case Job.header(job, name) do
            value when is_binary(value) and value != "" -> {:ok, value}
            _missing -> {:error, "the service task #{job.element_id} has no #{name} header"}
        end
    end

    @doc "The integer header `name` of `job`, or `default` when it is missing."
    @spec integer(Job.t(), String.t(), integer()) :: {:ok, integer()} | {:error, String.t()}
    def integer(%Job{} = job, name, default) do
        case Job.header(job, name) do
            nil ->
                {:ok, default}

            value ->
                case Integer.parse(String.trim(value)) do
                    {integer, ""} when integer > 0 -> {:ok, integer}
                    _other -> {:error, "the #{name} header of #{job.element_id} is not a positive integer"}
                end
        end
    end

    defp allowed(%Job{} = job, command) do
        config = Config.get()

        cond do
            job.source == :api and not config.cli_api_definitions ->
                {:error,
                 "#{job.element_id}: a deployed definition may not run commands " <>
                     "(smi.bpmn.cli.apiDefinitions)"}

            not allowed?(command, config.cli_allowed_commands) ->
                {:error, "#{job.element_id}: #{command} is not in smi.bpmn.cli.allowedCommands"}

            true ->
                :ok
        end
    end

    defp path?(command), do: String.contains?(command, ["/", "\\"])

    defp input(%Job{} = job) do
        case {Job.header(job, "input"), job.headers["inputVariable"]} do
            {nil, nil} -> {:ok, nil}
            {text, nil} -> {:ok, text}
            {_text, variable} -> variable_text(job, variable)
        end
    end

    defp variable_text(job, variable) do
        case Map.get(job.variables, variable) do
            nil -> {:error, "#{job.element_id}: the input variable #{variable} is not set"}
            text when is_binary(text) -> {:ok, text}
            value -> {:ok, value |> Variables.sanitize() |> JSON.encode!()}
        end
    end

    defp args(%Job{headers: %{"args" => raw}} = job) do
        case JSON.decode(raw) do
            {:ok, list} when is_list(list) ->
                if Enum.all?(list, &is_binary/1),
                    do: {:ok, Enum.map(list, &Variables.render(&1, job.variables))},
                    else: {:error, "the args of #{job.element_id} must be strings"}

            _words ->
                {:ok, raw |> OptionParser.split() |> Enum.map(&Variables.render(&1, job.variables))}
        end
    end

    defp args(_job), do: {:ok, []}

    defp env(%Job{headers: %{"env" => raw}} = job) do
        case JSON.decode(raw) do
            {:ok, %{} = env} ->
                {:ok,
                 Enum.map(env, fn {name, value} ->
                     {name, Variables.render(to_string(value), job.variables)}
                 end)}

            _not_an_object ->
                {:error, "the env of #{job.element_id} must be a JSON object"}
        end
    end

    defp env(_job), do: {:ok, []}

    defp exit_codes(%Job{} = job) do
        codes =
            job
            |> Job.header("successExitCodes", "0")
            |> String.split(",", trim: true)
            |> Enum.map(&Integer.parse(String.trim(&1)))

        if codes != [] and Enum.all?(codes, &match?({code, ""} when code >= 0, &1)),
            do: {:ok, Enum.map(codes, fn {code, ""} -> code end)},
            else: {:error, "the successExitCodes of #{job.element_id} are not exit statuses"}
    end

    # Created empty and restricted before the content is written, so it is never readable by others.
    defp write_private!(path, content) do
        file = File.open!(path, [:write, :exclusive, :binary])

        try do
            :ok = File.chmod(path, 0o600)
            IO.binwrite(file, content)
        after
            File.close(file)
        end
    end

    defp limit(output) when is_binary(output) and byte_size(output) > @max_output,
        do: binary_part(output, byte_size(output) - @max_output, @max_output)

    defp limit(output) when is_binary(output), do: output
    defp limit(output), do: inspect(output)

    defp tail(nil), do: ""

    defp tail(output) when is_binary(output),
        do: output |> String.slice(-2000, 2000) |> String.trim()

    defp tail(output), do: inspect(output)
end
