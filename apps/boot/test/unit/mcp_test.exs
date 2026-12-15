defmodule SetmyInfo.Boot.McpTest do
    use ExUnit.Case, async: true

    import ExUnit.CaptureLog
    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Mcp
    alias SetmyInfo.Boot.Mcp.Schema
    alias SetmyInfo.Boot.Security.Principal

    defmodule TestServer do
        use SetmyInfo.Boot.Mcp.Server

        @impl SetmyInfo.Boot.Mcp.Server
        def server_info, do: %{name: "test", version: "1.0.0"}

        @impl SetmyInfo.Boot.Mcp.Server
        def tools do
            [
                %{
                    name: "echo",
                    description: "Echoes",
                    inputSchema: %{
                        type: "object",
                        properties: %{text: %{type: "string", maxLength: 5}},
                        required: ["text"],
                        additionalProperties: false
                    }
                },
                %{name: "count", description: "Structured", inputSchema: %{type: "object"}},
                %{name: "fail", description: "Fails", inputSchema: %{type: "object"}},
                %{name: "crash", description: "Raises", inputSchema: %{type: "object"}},
                %{
                    name: "secret",
                    description: "Admins only",
                    inputSchema: %{type: "object"},
                    roles: ["admin"]
                }
            ]
        end

        @impl SetmyInfo.Boot.Mcp.Server
        def call_tool("echo", %{"text" => text}, _context), do: {:ok, text}
        def call_tool("count", _arguments, _context), do: {:ok, %{structured: %{count: 2}}}
        def call_tool("fail", _arguments, _context), do: {:error, "No such thing; list them first."}
        def call_tool("crash", _arguments, _context), do: raise("boom")
        def call_tool("secret", _arguments, %{principal: principal}), do: {:ok, principal.subject}

        @impl SetmyInfo.Boot.Mcp.Server
        def resources, do: [%{uri: "test://info", name: "info", mimeType: "text/plain"}]

        @impl SetmyInfo.Boot.Mcp.Server
        def read_resource("test://info" = uri, _context),
            do: {:ok, [%{uri: uri, mimeType: "text/plain", text: "info"}]}

        def read_resource(_uri, _context), do: {:error, :not_found}

        @impl SetmyInfo.Boot.Mcp.Server
        def prompts, do: [%{name: "greet", arguments: [%{name: "who", required: true}]}]

        @impl SetmyInfo.Boot.Mcp.Server
        def get_prompt("greet", %{"who" => who}, _context),
            do: {:ok, %{messages: [%{role: "user", content: %{type: "text", text: "Greet #{who}"}}]}}
    end

    @user %{principal: %Principal{subject: "alice", roles: ["user"], tenant_id: "t1"}}
    @admin %{principal: %Principal{subject: "root", roles: ["admin"], tenant_id: "t1"}}

    defp request(method, params \\ %{}, context \\ @user) do
        {:reply, reply} =
            Mcp.handle(
                %{"jsonrpc" => "2.0", "id" => 7, "method" => method, "params" => params},
                TestServer,
                context
            )

        reply
    end

    defp call(name, arguments, context \\ @user),
        do: request("tools/call", %{"name" => name, "arguments" => arguments}, context).result

    @ping %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"}

    defp post(body, principal, headers \\ []) do
        conn = conn(:post, "/", body) |> assign(:principal, principal)

        conn =
            Enum.reduce(headers, conn, fn {name, value}, conn -> put_req_header(conn, name, value) end)

        Mcp.Plug.call(conn, Mcp.Plug.init(server: TestServer))
    end

    describe "handle/3" do
        test "initialize answers the requested version, the capabilities the server has and its info" do
            reply = request("initialize", %{"protocolVersion" => "2025-03-26"})

            assert reply.id == 7
            assert reply.result.protocolVersion == "2025-03-26"
            assert reply.result.serverInfo == %{name: "test", version: "1.0.0"}
            assert Map.keys(reply.result.capabilities) |> Enum.sort() == [:prompts, :resources, :tools]
            refute Map.has_key?(reply.result, :instructions)

            assert request("initialize", %{"protocolVersion" => "1999-01-01"}).result.protocolVersion ==
                     hd(Mcp.protocol_versions())
        end

        test "ping, notifications and client answers" do
            assert request("ping").result == %{}

            assert Mcp.handle(
                     %{"jsonrpc" => "2.0", "method" => "notifications/initialized"},
                     TestServer,
                     @user
                   ) == :accepted

            assert Mcp.handle(%{"jsonrpc" => "2.0", "id" => 1, "result" => %{}}, TestServer, @user) ==
                     :accepted
        end

        test "tools/list shows the tools of the caller's roles, without the roles" do
            names = fn context ->
                request("tools/list", %{}, context).result.tools |> Enum.map(& &1.name)
            end

            assert names.(@user) == ["echo", "count", "fail", "crash"]
            assert "secret" in names.(@admin)
            refute Enum.any?(request("tools/list", %{}, @admin).result.tools, &Map.has_key?(&1, :roles))
        end

        test "tools/call: text, structured content, tool errors" do
            assert call("echo", %{"text" => "Tere"}) == %{
                     content: [%{type: "text", text: "Tere"}],
                     isError: false
                   }

            assert call("count", %{}) ==
                     %{
                         content: [%{type: "text", text: ~s({"count":2})}],
                         structuredContent: %{count: 2},
                         isError: false
                     }

            assert %{isError: true, content: [%{text: "No such thing; list them first."}]} =
                     call("fail", %{})
        end

        test "invalid arguments are a tool error the agent can correct" do
            assert %{isError: true, content: [%{text: text}]} =
                     call("echo", %{"text" => "too long", "x" => 1})

            assert text =~ "text: must be at most 5 characters"
            assert text =~ "x: is not allowed"

            assert %{isError: true, content: [%{text: "text: is required"}]} = call("echo", %{})
        end

        test "an unknown or forbidden tool is -32602, an exception -32603 without its text" do
            assert request("tools/call", %{"name" => "nope"}).error.code == -32_602
            assert request("tools/call", %{"name" => "secret"}).error.code == -32_602
            assert call("secret", %{}, @admin).content == [%{type: "text", text: "root"}]

            log =
                capture_log(fn -> send(self(), {:reply, request("tools/call", %{"name" => "crash"})}) end)

            assert_received {:reply, %{error: %{code: -32_603, message: "Internal error"}}}
            assert log =~ "boom"
        end

        test "resources and prompts" do
            assert [%{uri: "test://info"}] = request("resources/list").result.resources
            assert request("resources/templates/list").result.resourceTemplates == []

            assert [%{text: "info"}] =
                     request("resources/read", %{"uri" => "test://info"}).result.contents

            assert %{code: -32_002, data: %{uri: "test://none"}} =
                     request("resources/read", %{"uri" => "test://none"}).error

            assert [%{name: "greet"}] = request("prompts/list").result.prompts

            assert [%{content: %{text: "Greet Imre"}}] =
                     request("prompts/get", %{"name" => "greet", "arguments" => %{"who" => "Imre"}}).result.messages

            assert request("prompts/get", %{"name" => "greet"}).error.message ==
                     "Missing required arguments: who"

            assert request("prompts/get", %{"name" => "nope"}).error.code == -32_602
        end

        test "unknown methods, missing params, invalid messages and batches" do
            assert request("tools/destroy").error.code == -32_601
            assert request("tools/call").error.code == -32_602

            assert Mcp.handle(%{"id" => 1}, TestServer, @user) ==
                     {:reply, Mcp.error(nil, -32_600, "Invalid Request")}

            assert Mcp.handle(nil, TestServer, @user) ==
                     {:reply, Mcp.error(nil, -32_600, "Invalid Request")}

            batch = [
                %{"jsonrpc" => "2.0", "id" => 1, "method" => "ping"},
                %{"jsonrpc" => "2.0", "method" => "notifications/initialized"}
            ]

            assert [%{id: 1, result: %{}}] = Mcp.handle(batch, TestServer, @user)
            assert Mcp.handle([], TestServer, @user) == :accepted
        end
    end

    describe "Schema.validate/2" do
        test "types, required, bounds, enums, items" do
            schema = %{
                "type" => "object",
                "properties" => %{
                    "n" => %{"type" => "integer", "minimum" => 1, "maximum" => 3},
                    "kind" => %{"type" => "string", "enum" => ["a", "b"]},
                    "tags" => %{"type" => "array", "maxItems" => 2, "items" => %{"type" => "string"}}
                },
                "required" => ["n"]
            }

            assert Schema.validate(schema, %{"n" => 2, "kind" => "a", "tags" => ["x"]}) == :ok
            assert Schema.validate(schema, %{"n" => 0}) == {:error, "n: must be at least 1"}
            assert Schema.validate(schema, %{"n" => "2"}) == {:error, "n: must be an integer"}

            assert Schema.validate(schema, %{"n" => 1, "kind" => "c"}) ==
                     {:error, "kind: must be one of a, b"}

            assert {:error, message} = Schema.validate(schema, %{"n" => 1, "tags" => ["x", 2, "z"]})
            assert message =~ "tags: must have at most 2 items"
            assert message =~ "tags[1]: must be a string"
            assert Schema.validate(schema, []) == {:error, "arguments: must be an object"}
        end
    end

    describe "Plug" do
        test "answers a request with JSON, notifications with 202" do
            conn = post(@ping, @user.principal)
            assert conn.status == 200
            assert JSON.decode!(conn.resp_body) == %{"jsonrpc" => "2.0", "id" => 1, "result" => %{}}

            assert post(%{"jsonrpc" => "2.0", "method" => "notifications/initialized"}, @user.principal).status ==
                     202

            assert post(%{"_json" => [@ping]}, @user.principal).resp_body |> JSON.decode!() |> length() ==
                     1
        end

        test "refuses without a token, a foreign origin, an unknown protocol version, GET and sub paths" do
            conn = post(@ping, nil)
            assert conn.status == 401
            assert get_resp_header(conn, "www-authenticate") == ["Bearer"]

            assert post(@ping, @user.principal, [{"origin", "https://evil.example"}]).status == 403
            assert post(@ping, @user.principal, [{"mcp-protocol-version", "1999-01-01"}]).status == 400
            assert post(@ping, @user.principal, [{"mcp-protocol-version", "2025-06-18"}]).status == 200

            conn =
                conn(:get, "/")
                |> assign(:principal, @user.principal)
                |> Mcp.Plug.call(Mcp.Plug.init(server: TestServer))

            assert conn.status == 405
            assert get_resp_header(conn, "allow") == ["POST"]

            opts = Mcp.Plug.init(server: TestServer)
            assert conn(:post, "/other", @ping) |> Mcp.Plug.call(opts) |> Map.get(:status) == 404
        end

        test "roles and allowed origins of the endpoint" do
            opts =
                Mcp.Plug.init(
                    server: TestServer,
                    roles: ["admin"],
                    allowed_origins: ["http://localhost:8141"]
                )

            conn = conn(:post, "/", @ping) |> assign(:principal, @user.principal)
            assert Mcp.Plug.call(conn, opts).status == 403

            conn =
                conn(:post, "/", @ping)
                |> assign(:principal, @admin.principal)
                |> put_req_header("origin", "http://localhost:8141")

            assert Mcp.Plug.call(conn, opts).status == 200
        end
    end
end
