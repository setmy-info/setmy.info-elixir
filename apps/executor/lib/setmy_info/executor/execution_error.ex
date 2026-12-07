defmodule SetmyInfo.Executor.ExecutionError do
    @moduledoc """
    Why a command did not succeed. Returned as `{:error, error}` by
    `SetmyInfo.Executor.run/3` and `await/2`, raised by the `!` variants.
    Port of `info.setmy.exec.exceptions.ExecutionError` (java-exec).

    Java packed the reason into a cause chain (`IOException`,
    `ExecuteException`) and tests compared message strings. Here the reason
    is an atom to match on:

    | `reason`             | Meaning                                               | java-exec equivalent                         |
    |----------------------|-------------------------------------------------------|----------------------------------------------|
    | `:no_command`        | command is `nil` or blank                             | "Parameters are not passed / have zero items" |
    | `:enoent`            | executable not found                                  | `error=2, No such file or directory`         |
    | `:eacces`            | file exists but cannot be executed                    | `error=13, Permission denied`                |
    | `:invalid_cd`        | the `:cd` directory does not exist                    | -                                            |
    | `:timeout`           | still running after `:timeout` ms, process group killed | watchdog, exit value 143                   |
    | `:exit_status`       | exited with a status not in `:success_exit_codes`     | "Process exited with an error: N"            |

    `exit_status` and `output` are filled in whenever the process actually
    ran (`:timeout`, `:exit_status`), so a failure can be diagnosed from the
    error alone.
    """

    @type reason :: :no_command | :enoent | :eacces | :invalid_cd | :timeout | :exit_status

    @type t :: %__MODULE__{
            message: String.t(),
            reason: reason(),
            command: String.t() | nil,
            args: [String.t()],
            exit_status: integer() | nil,
            output: term()
          }

    defexception [:message, :reason, :command, args: [], exit_status: nil, output: nil]

    @doc false
    @spec new(reason(), keyword()) :: t()
    def new(reason, fields) do
        {detail, fields} = Keyword.pop(fields, :detail)
        error = struct!(__MODULE__, [{:reason, reason} | fields])
        %{error | message: message(error, detail)}
    end

    defp message(%{reason: :no_command}, _detail), do: "No command given for execution"

    defp message(%{reason: :enoent, command: command}, _detail),
        do: "Couldn't execute command #{inspect(command)}: not found"

    defp message(%{reason: :eacces, command: command}, _detail),
        do: "Couldn't execute command #{inspect(command)}: not executable (permission denied)"

    defp message(%{reason: :invalid_cd, command: command}, cd),
        do:
            "Couldn't execute command #{inspect(command)}: working directory #{inspect(cd)} does not exist"

    defp message(%{reason: :timeout, command: command, exit_status: status}, timeout),
        do:
            "Command #{inspect(command)} timed out after #{timeout} ms and was killed (exit status #{inspect(status)})"

    defp message(%{reason: :exit_status, command: command, exit_status: status}, accepted),
        do:
            "Command #{inspect(command)} exited with status #{status} (accepted: #{inspect(accepted)})"
end
