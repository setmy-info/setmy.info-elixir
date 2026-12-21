defmodule SetmyInfo.Bpmn.Workers do
    @moduledoc """
    The worker of each type (`SetmyInfo.Bpmn.Worker`): the built-in ones
    and those of the configuration (`SetmyInfo.Bpmn.Config`, `workers`),
    which win over a built-in one of the same type.

    | Type             | Worker                                  | Runs                              |
    |------------------|-----------------------------------------|-----------------------------------|
    | `cli`            | `SetmyInfo.Bpmn.Workers.Cli`            | any allowed command, args, env, input file |

    Anything more specific is either a CLI
    task with the right command and arguments, or a worker of the service.
    """

    require Logger

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Job
    alias SetmyInfo.Bpmn.Worker
    alias SetmyInfo.Bpmn.Workers.Cli

    @builtin %{"cli" => Cli}

    @doc "Every worker type and its module."
    @spec all() :: %{String.t() => module()}
    def all, do: Map.merge(@builtin, Config.get().workers)

    @doc "The worker of `type`: `{:ok, module}` or `:error`."
    @spec lookup(String.t() | nil) :: {:ok, module()} | :error
    def lookup(nil), do: :error
    def lookup(type), do: Map.fetch(all(), type)

    @doc """
    Whether a step of `worker` that a stop interrupted continues by itself at
    the next start: the task's header `resumable` (`"true"` / `"false"`)
    when it has one, otherwise the worker's `resumable?/0`, otherwise `false`.
    """
    @spec resumable?(module(), %{String.t() => String.t()}) :: boolean()
    def resumable?(worker, headers) do
        case Map.get(headers, "resumable") do
            "true" -> true
            "false" -> false
            _unset -> worker_resumable?(worker)
        end
    end

    defp worker_resumable?(worker) do
        Code.ensure_loaded?(worker) and function_exported?(worker, :resumable?, 0) and
            worker.resumable?() == true
    end

    @doc """
    Runs `job` with `worker`. A worker that raises, exits or answers
    something else than `t:SetmyInfo.Bpmn.Worker.result/0` fails the step,
    with the reason as text.
    """
    @spec run(module(), Job.t()) :: Worker.result()
    def run(worker, %Job{} = job) do
        case worker.execute(job) do
            {:ok, variables} when is_map(variables) ->
                {:ok, variables}

            {:error, reason} ->
                {:error, text(reason)}

            {:bpmn_error, code, message} ->
                {:bpmn_error, text(code), text(message)}

            other ->
                {:error, "#{inspect(worker)} answered #{inspect(other, limit: 5)}"}
        end
    rescue
        error ->
            Logger.error(Exception.format(:error, error, __STACKTRACE__))
            {:error, "#{inspect(worker)} raised: #{Exception.message(error)}"}
    catch
        :exit, reason -> {:error, "#{inspect(worker)} exited: #{inspect(reason, limit: 5)}"}
    end

    defp text(value) when is_binary(value), do: value
    defp text(value), do: inspect(value, limit: 10)
end
