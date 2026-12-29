defmodule SetmyInfo.ExampleService.Client do
    @moduledoc """
    Test client of the example service: tokens signed with the service's
    secret, and JSON requests over real HTTP (`:httpc`) for the integration
    and e2e tiers.
    """

    alias SetmyInfo.Boot.Security.Jwt

    @doc """
    `prefix` with a random suffix. Not `System.unique_integer/1`: that is unique
    in one VM only and gives the same values again in the next run, while the
    rows of the release's database stay from run to run.
    """
    @spec unique(String.t()) :: String.t()
    def unique(prefix),
        do: "#{prefix}-#{Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)}"

    @doc "A token for `tenant` with `roles`, valid for a minute; `tenant: nil` leaves the claim out."
    @spec token(binary(), [String.t()], String.t() | nil) :: String.t()
    def token(secret, roles, tenant) do
        claims = %{"sub" => "test", "roles" => roles, "exp" => System.os_time(:second) + 60}
        claims = if tenant, do: Map.put(claims, "tenantId", tenant), else: claims
        Jwt.sign(claims, secret)
    end

    @doc """
    Sends `method` to `http://127.0.0.1:<port><path>` with the bearer `token`
    (none when `nil`) and `body` as JSON (none when `nil`). Returns the status
    and the decoded JSON body.
    """
    @spec request(atom(), pos_integer(), String.t(), String.t() | nil, term()) ::
            {pos_integer(), term()}
    def request(method, port, path, token, body \\ nil) do
        url = ~c"http://127.0.0.1:#{port}#{path}"

        headers =
            if token, do: [{~c"authorization", String.to_charlist("Bearer " <> token)}], else: []

        request =
            if body == nil,
                do: {url, headers},
                else: {url, headers, ~c"application/json", JSON.encode!(body)}

        {:ok, {{_version, status, _reason}, _headers, response}} =
            :httpc.request(method, request, [], body_format: :binary)

        {status, JSON.decode!(response)}
    end

    @doc "Sends the MCP (JSON-RPC) request `method` with `params` to /mcp; the status and the decoded answer."
    @spec mcp(pos_integer(), String.t() | nil, String.t(), map()) :: {pos_integer(), map()}
    def mcp(port, token, method, params \\ %{}) do
        request(:post, port, "/mcp", token, %{jsonrpc: "2.0", id: 1, method: method, params: params})
    end

    @doc "Posts a GraphQL `query` with `variables`; the status and the decoded answer."
    @spec graphql(pos_integer(), String.t() | nil, String.t(), map()) :: {pos_integer(), map()}
    def graphql(port, token, query, variables \\ %{}) do
        request(:post, port, "/graphql", token, %{query: query, variables: variables})
    end
end
