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
end
