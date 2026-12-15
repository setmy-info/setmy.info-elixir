defmodule SetmyInfo.ExampleService.RouterTest do
    @moduledoc """
    Unit tier: the router in memory (`Plug.Test`), with a configuration built
    in memory. Only what is decided before the database is reached - health,
    authentication, roles, tenant, errors; the full stack is in the
    integration tier.
    """

    use ExUnit.Case, async: false

    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig
    alias SetmyInfo.ExampleService.Client
    alias SetmyInfo.ExampleService.Router

    @secret "router-unit-test-secret-0123456789"

    setup_all do
        jwt = %{"secret" => @secret, "rolesClaim" => "roles", "tenantClaim" => "tenantId"}
        smi = %{"security" => %{"jwt" => jwt}, "datasource" => %{"adapter" => "sqlite3"}}
        Configuration.put(:example_service, %ApplicationConfig{merged_configuration: %{"smi" => smi}})
        :ok
    end

    defp call(method, path, token \\ nil, body \\ nil) do
        conn = conn(method, path, body && JSON.encode!(body))
        conn = if body, do: put_req_header(conn, "content-type", "application/json"), else: conn
        conn = if token, do: put_req_header(conn, "authorization", "Bearer " <> token), else: conn
        Router.call(conn, Router.init([]))
    end

    defp body(conn), do: JSON.decode!(conn.resp_body)

    defp mcp(token, method, params \\ %{}) do
        call(:post, "/mcp", token, %{jsonrpc: "2.0", id: 1, method: method, params: params})
    end

    test "liveness answers UP without a token, with the security headers" do
        conn = call(:get, "/actuator/health/liveness")

        assert conn.status == 200
        assert body(conn) == %{"status" => "UP"}
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    end

    test "health and readiness are 503 DOWN without a database, info answers" do
        for path <- ["/actuator/health", "/actuator/health/readiness"] do
            conn = call(:get, path)
            assert conn.status == 503
            assert body(conn) == %{"status" => "DOWN", "components" => %{"db" => %{"status" => "DOWN"}}}
        end

        conn = call(:get, "/actuator/info")
        assert conn.status == 200
        assert body(conn)["app"]["name"] == "example_service"
        assert %{"branch" => _branch, "commit" => %{"id" => _id, "time" => _time}} = body(conn)["git"]
    end

    test "the public hello needs no token" do
        assert body(call(:get, "/api/public/hello")) == %{"message" => "Hello, World!"}
        assert body(call(:get, "/api/public/hello?name=Imre")) == %{"message" => "Hello, Imre!"}
        assert body(call(:get, "/api/public/hello?name[]=x")) == %{"message" => "Hello, World!"}
    end

    test "an unknown path is 404" do
        assert call(:get, "/nothing").status == 404
    end

    test "the API needs a token, a role and a tenant" do
        assert call(:get, "/api/examples").status == 401
        assert call(:get, "/api/examples", "not-a-token").status == 401
        assert call(:get, "/api/examples", Client.token(@secret, [], "t1")).status == 403
        assert call(:get, "/api/examples/1", Client.token(@secret, ["guest"], "t1")).status == 403

        conn = call(:get, "/api/examples", Client.token(@secret, ["user"], nil))
        assert conn.status == 403
        assert body(conn) == %{"error" => "no_tenant"}
    end

    test "only admin creates" do
        assert call(:post, "/api/examples", Client.token(@secret, ["user"], "t1"), %{text: "Tere"}).status ==
                 403
    end

    test "a body that is not JSON is 400, without the exception's text" do
        conn =
            conn(:post, "/api/examples", "{not json")
            |> put_req_header("content-type", "application/json")
            |> put_req_header("authorization", "Bearer " <> Client.token(@secret, ["admin"], "t1"))

        # Plug.ErrorHandler answers, then raises the error again for the caller (here the test).
        assert catch_error(Router.call(conn, Router.init([])))
        assert_received {_ref, {400, _headers, response}}
        assert JSON.decode!(response) == %{"error" => "Bad Request"}
    end

    describe "GraphQL refuses before the database" do
        test "without a token" do
            conn = call(:post, "/graphql", nil, %{query: "{ examples { id } }"})

            assert conn.status == 200
            assert [%{"message" => "unauthenticated"}] = body(conn)["errors"]
        end

        test "a mutation without admin, and a query without a tenant" do
            mutation = %{query: ~s|mutation { createExample(text: "Tere") { id } }|}
            conn = call(:post, "/graphql", Client.token(@secret, ["user"], "t1"), mutation)
            assert [%{"message" => "forbidden"}] = body(conn)["errors"]

            query = %{query: ~s|{ example(id: "1") { id } }|}
            conn = call(:post, "/graphql", Client.token(@secret, ["user"], nil), query)
            assert [%{"message" => "no_tenant"}] = body(conn)["errors"]
        end
    end

    describe "MCP before the database" do
        test "needs a token and a POST" do
            conn = mcp(nil, "ping")
            assert conn.status == 401
            assert get_resp_header(conn, "www-authenticate") == ["Bearer"]
            assert call(:get, "/mcp", Client.token(@secret, ["user"], "t1")).status == 405
        end

        test "initialize, and the tools of each role" do
            user = Client.token(@secret, ["user"], "t1")
            result = body(mcp(user, "initialize", %{protocolVersion: "2025-06-18"}))["result"]

            assert result["serverInfo"]["name"] == "example_service"
            assert Map.keys(result["capabilities"]) |> Enum.sort() == ["prompts", "resources", "tools"]

            names = fn token ->
                body(mcp(token, "tools/list"))["result"]["tools"] |> Enum.map(& &1["name"])
            end

            assert names.(user) == ["hello", "list_examples", "get_example"]
            assert "create_example" in names.(Client.token(@secret, ["admin"], "t1"))
            assert names.(Client.token(@secret, [], "t1")) == ["hello"]
        end

        test "hello, and tool errors that do not reach the database" do
            token = Client.token(@secret, ["user"], "t1")

            call_tool = fn token, name, arguments ->
                body(mcp(token, "tools/call", %{name: name, arguments: arguments}))["result"]
            end

            assert %{"content" => [%{"text" => "Hello, Imre!"}], "isError" => false} =
                     call_tool.(token, "hello", %{name: "Imre"})

            assert %{"isError" => true, "content" => [%{"text" => "id: must be an integer"}]} =
                     call_tool.(token, "get_example", %{id: "1"})

            assert %{"isError" => true, "content" => [%{"text" => "Your token has no tenant" <> _rest}]} =
                     call_tool.(Client.token(@secret, ["user"], nil), "list_examples", %{})

            assert body(mcp(token, "tools/call", %{name: "create_example", arguments: %{text: "x"}}))[
                     "error"
                   ]["code"] ==
                       -32_602
        end

        test "the service info resource" do
            token = Client.token(@secret, ["user"], "t1")

            assert [%{"uri" => "example://service/info"}] =
                     body(mcp(token, "resources/list"))["result"]["resources"]

            assert [%{"text" => text}] =
                     body(mcp(token, "resources/read", %{uri: "example://service/info"}))["result"][
                         "contents"
                     ]

            assert %{"name" => "example_service", "profiles" => profiles} = JSON.decode!(text)
            assert is_list(profiles)
        end
    end

    describe "API docs" do
        setup do
            on = %{
                "apiDocs" => %{"enabled" => true},
                "graphql" => %{"graphiql" => %{"enabled" => true}}
            }

            previous = Configuration.loaded!(:example_service)
            smi = Map.merge(previous.merged_configuration["smi"], on)
            Configuration.put(:example_service, %{previous | merged_configuration: %{"smi" => smi}})
            on_exit(fn -> Configuration.put(:example_service, previous) end)
        end

        test "OpenAPI documents every REST route, Swagger UI and GraphQL Playground are pages" do
            conn = call(:get, "/v3/api-docs")
            assert conn.status == 200
            spec = body(conn)
            assert spec["openapi"] == "3.1.0"

            assert Map.keys(spec["paths"]) |> Enum.sort() == [
                     "/actuator/health",
                     "/actuator/health/liveness",
                     "/actuator/health/readiness",
                     "/actuator/info",
                     "/api/examples",
                     "/api/examples/{id}",
                     "/api/public/hello"
                   ]

            assert call(:get, "/swagger-ui.html").resp_body =~ "swagger-ui-bundle.js"

            conn =
                :get
                |> conn("/graphiql")
                |> put_req_header("accept", "text/html")
                |> Router.call(Router.init([]))

            assert conn.status == 200
            assert conn.resp_body =~ "GraphQL Playground"
        end
    end

    test "API docs are 404 when switched off" do
        for path <- ["/v3/api-docs", "/swagger-ui.html", "/graphiql"],
            do: assert(call(:get, path).status == 404)
    end

    describe "pages" do
        test "the static page, its CSS and JavaScript, with the strict CSP; / redirects to it" do
            conn = call(:get, "/index.html")
            assert conn.status == 200
            assert conn.resp_body =~ ~s(<script src="/js/app.js" defer></script>)
            assert [csp] = get_resp_header(conn, "content-security-policy")
            assert csp =~ "script-src 'self'"

            assert call(:get, "/css/site.css").status == 200
            assert call(:get, "/js/app.js").resp_body =~ "textContent"

            conn = call(:get, "/")
            assert conn.status == 302
            assert get_resp_header(conn, "location") == ["/index.html"]
        end

        test "files outside the listed ones are not served" do
            assert call(:get, "/../mix.exs").status in [400, 404]
            assert call(:get, "/favicon.ico").status == 404
        end

        test "the template page writes a script name as text everywhere" do
            name = URI.encode_www_form(~s|<script>alert("x")</script>"autofocus onfocus="alert(1)|)
            conn = call(:get, "/greeting?name=" <> name)

            assert conn.status == 200
            assert ["text/html" <> _charset] = get_resp_header(conn, "content-type")
            assert [_csp] = get_resp_header(conn, "content-security-policy")
            refute conn.resp_body =~ "<script>alert"
            refute conn.resp_body =~ ~s|"autofocus onfocus="|
            assert conn.resp_body =~ "<h1>Hello, &lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;"

            assert conn.resp_body =~
                     ~s|value="&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;&quot;autofocus|

            assert conn.resp_body =~ "<li>&lt;</li>"
        end

        test "the template page without a name greets the World" do
            assert call(:get, "/greeting").resp_body =~ "<h1>Hello, World!</h1>"
            assert call(:get, "/greeting?name[]=x").resp_body =~ "<h1>Hello, World!</h1>"
        end
    end
end
