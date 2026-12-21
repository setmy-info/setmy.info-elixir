defmodule SetmyInfo.Boot.Lifecycle.Participant do
    @moduledoc """
    A part of a service with work in progress, stopped in order by
    `SetmyInfo.Boot.Lifecycle`. Every callback is called from the lifecycle
    process; a callback that raises or exits is logged and the others still
    run.
    """

    @doc "The name in `SetmyInfo.Boot.Lifecycle.status/0`, `\"bpmn\"`."
    @callback name() :: String.t()

    @doc "Stop taking new work; what runs goes on. Called again before the drain."
    @callback prepare_shutdown() :: :ok

    @doc "Take new work again."
    @callback cancel_shutdown() :: :ok

    @doc """
    Wait at most `timeout` ms until the work in progress is done, then leave
    what is left in a state the next start continues from. `:ok` when
    everything finished, else anything that describes what is left (logged).
    """
    @callback drain(timeout :: non_neg_integer()) :: :ok | {:timeout, map()}

    @doc "A JSON-ready map of the work in progress, for the status endpoint and page."
    @callback status() :: map()
end
