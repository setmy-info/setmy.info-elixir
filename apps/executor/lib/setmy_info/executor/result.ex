defmodule SetmyInfo.Executor.Result do
    @moduledoc """
    A finished command whose exit status was accepted (see the
    `:success_exit_codes` option of `SetmyInfo.Executor.run/3`).

    `output` is whatever the `:into` collectable produced - a binary by
    default. `java-exec` threw the output away (its `PumpStreamHandler` was
    a TODO); here it is always available.
    """

    @enforce_keys [:command, :executable, :args, :exit_status, :output, :duration_ms]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            command: String.t(),
            executable: String.t(),
            args: [String.t()],
            exit_status: non_neg_integer(),
            output: term(),
            duration_ms: non_neg_integer()
          }
end
