defmodule SetmyInfo.ExampleService.Router do
    @moduledoc """
    The HTTP API of the example service, `Plug.Router` (ADR-0046):

    | Method | Path                 | Roles          | Answer                                  |
    |--------|----------------------|----------------|-----------------------------------------|
    | GET    | `/actuator/health`   | public         | `{"status": "UP", ...}`, see `SetmyInfo.Boot.Actuator` |
    | GET    | `/actuator/health/liveness`, `/actuator/health/readiness`, `/actuator/info` | public | probes, build info |
    | GET    | `/api/public/hello`  | public         | `{"message": "Hello, <name>!"}`, `?name=` optional |
    | GET    | `/api/examples`      | `user`/`admin` | the tenant's examples                   |
    | GET    | `/api/examples/:id`  | `user`/`admin` | one example, 404 when not the tenant's  |
    | POST   | `/api/examples`      | `admin`        | 201 and the example, 422 when invalid   |
    | POST   | `/graphql`           | per field      | GraphQL, see `SetmyInfo.ExampleService.GraphQL.Schema` |

    Every other caller is identified by a JWT bearer token
    (`SetmyInfo.Boot.Security.Authentication`): its roles allow the call, its
    tenant selects the rows. A token without a tenant gets 403 on tenant data.

        curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8141/api/examples
        curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \\
             -d '{"text": "Hello"}' http://127.0.0.1:8141/api/examples
    """

    use Plug.Router
    use Plug.ErrorHandler

    import SetmyInfo.Boot.Web, only: [authorized: 3, json: 3]

    require SetmyInfo.Boot.Actuator

    alias Plug.Conn.Status
    alias SetmyInfo.Boot.Web
    alias SetmyInfo.ExampleService.Examples
    alias SetmyInfo.ExampleService.Examples.Example

    @readers ["user", "admin"]
    @writers ["admin"]

    # Tags each request's log lines with a request_id, then logs the request and its answer.
    plug(Plug.RequestId)
    plug(Plug.Logger)
    # ADR-0046 security headers on every response, the errors included.
    plug(SetmyInfo.Commons.Web.SecurityHeaders)
    # Before the body is read: a request with a bad token is refused unread.
    plug(SetmyInfo.Boot.Security.Authentication, otp_app: :example_service)
    # ADR-0046: an explicit body size limit; JSON only, decoded by the stdlib.
    plug(Plug.Parsers,
        parsers: [:json],
        pass: ["application/json"],
        json_decoder: JSON,
        length: 1_000_000
    )

    plug(:graphql_context)
    plug(:match)
    plug(:dispatch)

    forward("/actuator",
        to: SetmyInfo.Boot.Actuator,
        init_opts: [
            otp_app: :example_service,
            git: SetmyInfo.Boot.Actuator.git(),
            checks: [db: {SetmyInfo.ExampleService.Repo, :health, []}]
        ]
    )

    # Without a token: a plain request and response.
    get "/api/public/hello" do
        name =
            case conn.query_params["name"] do
                name when is_binary(name) and name != "" -> String.slice(name, 0, 100)
                _absent_or_not_text -> "World"
            end

        json(conn, 200, %{message: "Hello, #{name}!"})
    end

    get "/api/examples" do
        with_tenant(conn, @readers, fn tenant_id ->
            json(conn, 200, tenant_id |> Examples.list() |> Enum.map(&Example.to_view/1))
        end)
    end

    get "/api/examples/:id" do
        with_tenant(conn, @readers, fn tenant_id ->
            case Examples.get(tenant_id, id) do
                nil -> json(conn, 404, %{error: "not_found"})
                example -> json(conn, 200, Example.to_view(example))
            end
        end)
    end

    post "/api/examples" do
        with_tenant(conn, @writers, fn tenant_id ->
            case Examples.create(tenant_id, conn.body_params) do
                {:ok, example} -> json(conn, 201, Example.to_view(example))
                {:error, changeset} -> json(conn, 422, %{errors: Web.changeset_errors(changeset)})
            end
        end)
    end

    # Complexity limit (ADR-0046): a query costs one per field and list item; a deeper or
    # wider one is refused before it runs.
    forward("/graphql",
        to: Absinthe.Plug,
        init_opts: [
            schema: SetmyInfo.ExampleService.GraphQL.Schema,
            json_codec: SetmyInfo.Boot.Json,
            analyze_complexity: true,
            max_complexity: 200
        ]
    )

    match _ do
        json(conn, 404, %{error: "not_found"})
    end

    # Plug.ErrorHandler: the status of the exception (400 for an unreadable body, 413 for a
    # body over the limit, 500 otherwise) with its standard text, never the exception itself.
    @impl Plug.ErrorHandler
    def handle_errors(conn, _error) do
        json(conn, conn.status, %{error: Status.reason_phrase(conn.status)})
    end

    defp graphql_context(conn, _opts) do
        Absinthe.Plug.put_options(conn, context: %{principal: conn.assigns[:principal]})
    end

    defp with_tenant(conn, roles, fun) do
        authorized(conn, roles, fn
            %{tenant_id: nil} -> json(conn, 403, %{error: "no_tenant"})
            %{tenant_id: tenant_id} -> fun.(tenant_id)
        end)
    end
end
