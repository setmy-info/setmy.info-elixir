defmodule SetmyInfo.Boot.Mcp.Plug do
    @moduledoc """
    The MCP endpoint over HTTP (Streamable HTTP transport, JSON answers only):

        forward "/mcp",
            to: SetmyInfo.Boot.Mcp.Plug,
            init_opts: [server: MyService.Mcp, roles: [], allowed_origins: []]

    Mount it after `SetmyInfo.Boot.Security.Authentication` and `Plug.Parsers`
    (JSON) in the router, like the REST routes.

    | Request                                  | Answer                                          |
    |------------------------------------------|-------------------------------------------------|
    | POST a JSON-RPC request or a list        | 200, `application/json`, the answer             |
    | POST only notifications or answers       | 202, no body                                    |
    | without a valid token                    | 401, `WWW-Authenticate: Bearer`                 |
    | without one of `:roles` (`[]`: any caller) | 403                                           |
    | an `Origin` not in `:allowed_origins`    | 403 - a browser page must not reach the server (DNS rebinding) |
    | an unknown `MCP-Protocol-Version`        | 400                                             |
    | GET (an SSE stream), DELETE (a session)  | 405, `Allow: POST`: this server has neither     |

    Options: `:server` (required, a `SetmyInfo.Boot.Mcp.Server`), `:roles`
    (default `[]`), `:allowed_origins` (default `[]`: requests with an
    `Origin` header are refused; command line agents send none).
    """

    @behaviour Plug

    import Plug.Conn

    alias SetmyInfo.Boot.Mcp
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Web

    @impl Plug
    def init(opts) do
        %{
            server: Keyword.fetch!(opts, :server),
            roles: Keyword.get(opts, :roles, []),
            allowed_origins: Keyword.get(opts, :allowed_origins, [])
        }
    end

    @impl Plug
    def call(%Plug.Conn{path_info: []} = conn, opts) do
        with :ok <- method(conn),
             :ok <- origin(conn, opts.allowed_origins),
             {:ok, principal} <- authorize(conn, opts.roles),
             :ok <- protocol_version(conn) do
            answer(conn, Mcp.handle(message(conn), opts.server, %{principal: principal}))
        else
            {:halt, conn_fun} -> conn_fun.(conn)
        end
    end

    def call(conn, _opts), do: Web.json(conn, 404, %{error: "not_found"})

    defp method(%Plug.Conn{method: "POST"}), do: :ok

    defp method(_conn),
        do:
            {:halt,
             &(&1 |> put_resp_header("allow", "POST") |> Web.json(405, %{error: "method_not_allowed"}))}

    defp origin(conn, allowed) do
        case get_req_header(conn, "origin") do
            [] ->
                :ok

            [origin | _more] ->
                if origin in allowed,
                    do: :ok,
                    else: {:halt, &Web.json(&1, 403, %{error: "forbidden_origin"})}
        end
    end

    defp authorize(conn, roles) do
        case Principal.authorize(conn.assigns[:principal], roles) do
            {:ok, principal} ->
                {:ok, principal}

            {:error, :unauthenticated} ->
                {:halt,
                 &(&1
                     |> put_resp_header("www-authenticate", "Bearer")
                     |> Web.json(401, %{error: "unauthorized"}))}

            {:error, :forbidden} ->
                {:halt, &Web.json(&1, 403, %{error: "forbidden"})}
        end
    end

    # Sent by clients after initialize; an absent header means a client older than the header.
    defp protocol_version(conn) do
        case get_req_header(conn, "mcp-protocol-version") do
            [] ->
                :ok

            [version | _more] ->
                if version in Mcp.protocol_versions(),
                    do: :ok,
                    else:
                        {:halt,
                         &Web.json(
                             &1,
                             400,
                             Mcp.error(nil, -32_600, "Unsupported protocol version: #{version}")
                         )}
        end
    end

    # Plug.Parsers puts a JSON array under "_json". An unparsed body (Plug.Conn.Unfetched) is a
    # map too: Mcp.handle/3 answers it as an invalid request.
    defp message(%Plug.Conn{body_params: %{"_json" => list}}) when is_list(list), do: list
    defp message(%Plug.Conn{body_params: body}), do: body

    defp answer(conn, :accepted), do: send_resp(conn, 202, "")
    defp answer(conn, {:reply, reply}), do: Web.json(conn, 200, reply)
    defp answer(conn, replies) when is_list(replies), do: Web.json(conn, 200, replies)
end
