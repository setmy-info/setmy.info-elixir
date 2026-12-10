defmodule SetmyInfo.Boot.Json do
    @moduledoc """
    The stdlib `JSON` (ADR-0046) behind the interface that libraries written
    for Jason call: `encode!/2` and `decode/1`, with options they may pass and
    `JSON` does not take. For example `Absinthe.Plug`, whose default codec is
    Jason:

        forward "/graphql", to: Absinthe.Plug, init_opts: [schema: MySchema, json_codec: SetmyInfo.Boot.Json]

    Options are ignored: `JSON` has no pretty printing and never creates atoms
    from input, which is what is wanted for untrusted data.
    """

    @doc "Encodes `value` to a JSON string; `opts` are ignored."
    @spec encode!(term(), keyword()) :: String.t()
    def encode!(value, _opts \\ []), do: JSON.encode!(value)

    @doc "Decodes a JSON string: `{:ok, term}` or `{:error, reason}`; `opts` are ignored."
    @spec decode(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
    def decode(json, _opts \\ []), do: JSON.decode(json)

    @doc "Decodes a JSON string, raising `JSON.DecodeError`; `opts` are ignored."
    @spec decode!(String.t(), keyword()) :: term()
    def decode!(json, _opts \\ []), do: JSON.decode!(json)
end
