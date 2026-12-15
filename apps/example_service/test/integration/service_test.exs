defmodule SetmyInfo.ExampleService.ServiceTest do
    @moduledoc """
    Integration tier: the whole service in the test VM - configuration,
    migrations, repository, REST and GraphQL - from HTTP down to the
    database. Started by hand with serving on, on a port and an SQLite file
    of its own, given as environment variable overrides (the Spring Boot way),
    so the release daemon the e2e tier talks to is untouched.
    """

    use ExUnit.Case, async: false

    alias SetmyInfo.ExampleService.Client
    alias SetmyInfo.ExampleService.Examples

    @moduletag :integration

    @port 48_951
    @secret "integration-test-secret-0123456789"

    setup_all do
        database =
            Path.join(System.tmp_dir!(), "example_service-#{System.unique_integer([:positive])}.db")

        overrides = %{
            "SMI_SERVER_PORT" => Integer.to_string(@port),
            "SMI_DATASOURCE_ADAPTER" => "sqlite3",
            "SMI_DATASOURCE_DATABASE" => database,
            "SMI_SECURITY_JWT_SECRET" => @secret
        }

        saved = Map.new(overrides, fn {name, _value} -> {name, System.get_env(name)} end)
        System.put_env(overrides)
        Application.put_env(:example_service, :serve, true)

        on_exit(fn ->
            Application.stop(:example_service)
            Application.put_env(:example_service, :serve, false)
            Application.delete_env(:example_service, :port)

            Enum.each(saved, fn
                {name, nil} -> System.delete_env(name)
                {name, value} -> System.put_env(name, value)
            end)

            Enum.each(Path.wildcard(database <> "*"), &File.rm!/1)
        end)

        {:ok, _apps} = Application.ensure_all_started(:example_service)
        :ok
    end

    defp token(roles, tenant \\ "integration"), do: Client.token(@secret, roles, tenant)

    defp tool(token, name, arguments) do
        {200, %{"result" => result}} =
            Client.mcp(@port, token, "tools/call", %{name: name, arguments: arguments})

        result
    end

    describe "the service layer" do
        test "creates, lists and gets inside one tenant only" do
            {:ok, example} = Examples.create("tenant-a", %{"text" => "only a"})

            assert example.id in Enum.map(Examples.list("tenant-a"), & &1.id)
            refute example.id in Enum.map(Examples.list("tenant-b"), & &1.id)
            assert Examples.get("tenant-a", example.id).text == "only a"
            assert Examples.get("tenant-a", Integer.to_string(example.id)).text == "only a"
            assert Examples.get("tenant-b", example.id) == nil
            assert Examples.get("tenant-a", "not-an-id") == nil
        end

        test "refuses an invalid example" do
            assert {:error, changeset} = Examples.create("tenant-a", %{"text" => ""})
            refute changeset.valid?
        end
    end

    describe "REST" do
        test "actuator health with the database, and the public hello" do
            up = %{"status" => "UP", "components" => %{"db" => %{"status" => "UP"}}}
            assert Client.request(:get, @port, "/actuator/health", nil) == {200, up}

            assert Client.request(:get, @port, "/actuator/health/liveness", nil) ==
                     {200, %{"status" => "UP"}}

            assert Client.request(:get, @port, "/api/public/hello?name=Tere", nil) ==
                     {200, %{"message" => "Hello, Tere!"}}
        end

        test "admin creates, user reads, another tenant does not see it" do
            assert {201, %{"id" => id, "text" => "Tere REST", "insertedAt" => inserted_at}} =
                     Client.request(:post, @port, "/api/examples", token(["admin"]), %{
                         text: "Tere REST"
                     })

            assert is_binary(inserted_at)

            {200, examples} = Client.request(:get, @port, "/api/examples", token(["user"]))
            assert %{"id" => ^id} = Enum.find(examples, &(&1["id"] == id))

            assert {200, %{"text" => "Tere REST"}} =
                     Client.request(:get, @port, "/api/examples/#{id}", token(["user"]))

            assert {404, _body} =
                     Client.request(:get, @port, "/api/examples/#{id}", token(["user"], "other"))
        end

        test "an invalid example is 422 with the errors" do
            assert {422, %{"errors" => %{"text" => ["can't be blank"]}}} =
                     Client.request(:post, @port, "/api/examples", token(["admin"]), %{text: ""})
        end

        test "without a token is 401" do
            assert {401, %{"error" => "unauthorized"}} =
                     Client.request(:get, @port, "/api/examples", nil)
        end
    end

    describe "GraphQL" do
        test "a mutation creates and the queries read, in the caller's tenant" do
            mutation = "mutation($text: String!) { createExample(text: $text) { id text } }"

            assert {200, %{"data" => %{"createExample" => %{"id" => id, "text" => "Tere GraphQL"}}}} =
                     Client.graphql(@port, token(["admin"], "graphql"), mutation, %{
                         text: "Tere GraphQL"
                     })

            assert {200, %{"data" => %{"examples" => examples}}} =
                     Client.graphql(
                         @port,
                         token(["user"], "graphql"),
                         "{ examples { id text insertedAt } }"
                     )

            assert Enum.any?(examples, &(&1["id"] == id))

            query = "query($id: ID!) { example(id: $id) { text } }"

            assert {200, %{"data" => %{"example" => %{"text" => "Tere GraphQL"}}}} =
                     Client.graphql(@port, token(["user"], "graphql"), query, %{id: id})

            assert {200, %{"data" => %{"example" => nil}}} =
                     Client.graphql(@port, token(["user"], "other"), query, %{id: id})
        end

        test "an invalid example is a GraphQL error" do
            mutation = ~s|mutation { createExample(text: "") { id } }|

            assert {200, %{"errors" => [%{"message" => "text can't be blank"}]}} =
                     Client.graphql(@port, token(["admin"]), mutation)
        end
    end

    describe "MCP" do
        test "an example created by an admin tool is listed and read by a user of the same tenant only" do
            assert %{"isError" => false, "structuredContent" => %{"id" => id, "text" => "Tere MCP"}} =
                     tool(token(["admin"], "mcp"), "create_example", %{text: "Tere MCP"})

            user = token(["user"], "mcp")

            assert %{"structuredContent" => %{"examples" => examples, "count" => count}} =
                     tool(user, "list_examples", %{})

            assert count == length(examples)
            assert Enum.any?(examples, &(&1["id"] == id))

            assert %{"structuredContent" => %{"text" => "Tere MCP"}} =
                     tool(user, "get_example", %{id: id})

            assert %{"isError" => true} = tool(token(["user"], "other"), "get_example", %{id: id})

            assert {200, %{"result" => %{"contents" => [%{"text" => text}]}}} =
                     Client.mcp(@port, user, "resources/read", %{uri: "example://examples/#{id}"})

            assert JSON.decode!(text)["text"] == "Tere MCP"

            assert {200, %{"error" => %{"code" => -32_002}}} =
                     Client.mcp(@port, token(["user"], "other"), "resources/read", %{
                         uri: "example://examples/#{id}"
                     })
        end

        test "a validation error of the service is a tool error, and the prompt embeds the examples" do
            assert %{
                     "isError" => true,
                     "content" => [%{"text" => "text: must be at most 512 characters"}]
                   } =
                       tool(token(["admin"], "mcp"), "create_example", %{text: String.duplicate("x", 513)})

            tool(token(["admin"], "mcp-prompt"), "create_example", %{text: "For review"})

            assert {200,
                    %{
                        "result" => %{
                            "messages" => [
                                %{"content" => %{"text" => text}},
                                %{"content" => %{"resource" => resource}}
                            ]
                        }
                    }} =
                     Client.mcp(@port, token(["user"], "mcp-prompt"), "prompts/get", %{
                         name: "review_examples",
                         arguments: %{focus: "spelling"}
                     })

            assert text =~ "Focus on spelling"
            assert JSON.decode!(resource["text"]) |> Enum.map(& &1["text"]) == ["For review"]
        end
    end
end
