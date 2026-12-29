defmodule SetmyInfo.ExampleService.ServerTest do
    @moduledoc """
    E2E tier: real HTTP requests against the service's own OTP release, the
    daemon started by the tier's pre step (`mix server.start`, the umbrella's
    lifecycle.exs) with the active profile - `ci` in Jenkins, `local` by
    default. The port and the JWT secret are read from the same configuration
    the daemon reads (`SMI_PROFILES`, the profile's yaml, the environment).
    """

    use ExUnit.Case, async: true

    import ExUnit.CaptureIO

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.ExampleService.Cli
    alias SetmyInfo.ExampleService.Client

    @moduletag :e2e

    setup_all do
        Configuration.load(:example_service, [])

        %{
            port: Configuration.fetch!(:example_service, "smi.server.port"),
            secret: Configuration.fetch!(:example_service, "smi.security.jwt.secret"),
            tenant: Client.unique("e2e")
        }
    end

    test "actuator health, info and the public hello", %{port: port} do
        up = %{"status" => "UP", "components" => %{"db" => %{"status" => "UP"}}}
        assert Client.request(:get, port, "/actuator/health/readiness", nil) == {200, up}

        assert {200, %{"app" => %{"name" => "example_service"}}} =
                 Client.request(:get, port, "/actuator/info", nil)

        assert Client.request(:get, port, "/api/public/hello", nil) ==
                 {200, %{"message" => "Hello, World!"}}
    end

    test "the CLI tool: --health of the running service, exit status 1 for another answer",
         context do
        url = "http://127.0.0.1:#{context.port}"

        assert capture_io(fn -> assert Cli.main(["--health", url <> "/actuator/health"]) == 0 end) =~
                 "UP"

        assert capture_io(:stderr, fn ->
                 assert Cli.main(["--health", url <> "/api/examples"]) == 1
               end) =~
                   "answers 401"
    end

    test "the API refuses a request without a token", %{port: port} do
        assert {401, _body} = Client.request(:get, port, "/api/examples", nil)
    end

    test "REST: an example created by admin is read by user of the same tenant only", context do
        %{port: port, secret: secret, tenant: tenant} = context
        admin = Client.token(secret, ["admin"], tenant)

        assert {201, %{"id" => id}} =
                 Client.request(:post, port, "/api/examples", admin, %{text: "Tere e2e"})

        assert {200, [%{"id" => ^id, "text" => "Tere e2e"}]} =
                 Client.request(:get, port, "/api/examples", Client.token(secret, ["user"], tenant))

        assert {404, _body} =
                 Client.request(
                     :get,
                     port,
                     "/api/examples/#{id}",
                     Client.token(secret, ["user"], "other")
                 )
    end

    test "GraphQL: create and read in one tenant", %{port: port, secret: secret} do
        token = Client.token(secret, ["admin"], Client.unique("e2e-graphql"))

        assert {200, %{"data" => %{"createExample" => %{"id" => id}}}} =
                 Client.graphql(port, token, ~s|mutation { createExample(text: "Tere") { id } }|)

        assert {200, %{"data" => %{"examples" => [%{"id" => ^id, "text" => "Tere"}]}}} =
                 Client.graphql(port, token, "{ examples { id text } }")
    end

    test "MCP: initialize and a tool over the release", %{
        port: port,
        secret: secret,
        tenant: tenant
    } do
        token = Client.token(secret, ["user"], tenant)

        assert {200, %{"result" => %{"serverInfo" => %{"name" => "example_service"}}}} =
                 Client.mcp(port, token, "initialize", %{protocolVersion: "2025-06-18"})

        assert {200, %{"result" => %{"content" => [%{"text" => "Hello, e2e!"}]}}} =
                 Client.mcp(port, token, "tools/call", %{name: "hello", arguments: %{name: "e2e"}})
    end
end
