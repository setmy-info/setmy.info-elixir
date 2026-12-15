defmodule SetmyInfo.ExampleService.Mcp do
    @moduledoc """
    The MCP server of the example service at `POST /mcp`
    (`SetmyInfo.Boot.Mcp.Plug`): every MCP case once, on the same examples
    the REST and GraphQL APIs serve. Copy the case you need.

    | Name                       | Kind               | Case                                                      |
    |----------------------------|--------------------|-----------------------------------------------------------|
    | `hello`                    | tool               | read-only, optional argument, plain text, no tenant       |
    | `list_examples`            | tool               | tenant data, `outputSchema` and `structuredContent`, a limit |
    | `get_example`              | tool               | required integer argument, a tool error the agent can act on |
    | `create_example`           | tool               | a write, `admin` only (hidden from other callers), validation errors |
    | `example://service/info`   | resource           | fixed URI, JSON                                           |
    | `example://examples/{id}`  | resource template  | one tenant row by URI                                      |
    | `review_examples`          | prompt             | an argument, the tenant's examples embedded as a resource |

    The tenant always comes from the token (the context's principal), never
    from arguments: a tool cannot be talked into another tenant's rows.
    """

    use SetmyInfo.Boot.Mcp.Server

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Web
    alias SetmyInfo.ExampleService.Examples
    alias SetmyInfo.ExampleService.Examples.Example

    @list_limit 100

    @example_schema %{
        type: "object",
        properties: %{
            id: %{type: "integer"},
            text: %{type: "string"},
            insertedAt: %{type: "string", description: "ISO 8601, UTC"}
        },
        required: ["id", "text"]
    }

    @impl SetmyInfo.Boot.Mcp.Server
    def server_info do
        %{name: "example_service", title: "setmy.info example service", version: version()}
    end

    # Read by the client at initialize and usually given to the model: when to use this server.
    @impl SetmyInfo.Boot.Mcp.Server
    def instructions do
        "Examples are short texts of the caller's tenant. Use list_examples to see them, get_example for one, " <>
            "create_example to add one (admin only)."
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def tools do
        [
            %{
                name: "hello",
                title: "Say hello",
                description: "Greets a person by name. Use it to check that the connection works.",
                inputSchema: %{
                    type: "object",
                    properties: %{
                        name: %{
                            type: "string",
                            description: "Who to greet; World when left out",
                            maxLength: 100
                        }
                    },
                    additionalProperties: false
                },
                annotations: %{readOnlyHint: true, openWorldHint: false}
            },
            %{
                name: "list_examples",
                title: "List examples",
                description:
                    "Lists the examples of the caller's tenant, oldest first, at most #{@list_limit}. " <>
                        "Returns their id and text.",
                inputSchema: %{
                    type: "object",
                    properties: %{
                        limit: %{
                            type: "integer",
                            minimum: 1,
                            maximum: @list_limit,
                            description: "How many, default #{@list_limit}"
                        }
                    },
                    additionalProperties: false
                },
                outputSchema: %{
                    type: "object",
                    properties: %{
                        examples: %{type: "array", items: @example_schema},
                        count: %{type: "integer"}
                    },
                    required: ["examples", "count"]
                },
                annotations: %{readOnlyHint: true, openWorldHint: false},
                roles: ["user", "admin"]
            },
            %{
                name: "get_example",
                title: "Get an example",
                description:
                    "Returns one example of the caller's tenant by its id. Use list_examples to find ids.",
                inputSchema: %{
                    type: "object",
                    properties: %{id: %{type: "integer", minimum: 1, description: "The example's id"}},
                    required: ["id"],
                    additionalProperties: false
                },
                outputSchema: @example_schema,
                annotations: %{readOnlyHint: true, openWorldHint: false},
                roles: ["user", "admin"]
            },
            %{
                name: "create_example",
                title: "Create an example",
                description:
                    "Adds an example with the given text to the caller's tenant and returns it with its id.",
                inputSchema: %{
                    type: "object",
                    properties: %{
                        text: %{
                            type: "string",
                            minLength: 1,
                            maxLength: 512,
                            description: "The text, 1 to 512 characters"
                        }
                    },
                    required: ["text"],
                    additionalProperties: false
                },
                outputSchema: @example_schema,
                annotations: %{
                    readOnlyHint: false,
                    destructiveHint: false,
                    idempotentHint: false,
                    openWorldHint: false
                },
                roles: ["admin"]
            }
        ]
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def call_tool("hello", arguments, _context) do
        {:ok, "Hello, #{Map.get(arguments, "name") || "World"}!"}
    end

    def call_tool("list_examples", arguments, context) do
        with {:ok, tenant_id} <- tenant(context) do
            examples =
                tenant_id |> Examples.list() |> Enum.take(Map.get(arguments, "limit", @list_limit))

            views = Enum.map(examples, &Example.to_view/1)
            {:ok, %{structured: %{examples: views, count: length(views)}}}
        end
    end

    def call_tool("get_example", %{"id" => id}, context) do
        with {:ok, tenant_id} <- tenant(context) do
            case Examples.get(tenant_id, id) do
                nil -> {:error, "No example #{id} in your tenant. Call list_examples to see the ids."}
                example -> {:ok, %{structured: Example.to_view(example)}}
            end
        end
    end

    def call_tool("create_example", arguments, context) do
        with {:ok, tenant_id} <- tenant(context) do
            case Examples.create(tenant_id, Map.take(arguments, ["text"])) do
                {:ok, example} -> {:ok, %{structured: Example.to_view(example)}}
                {:error, changeset} -> {:error, "Not created: " <> errors(changeset)}
            end
        end
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def resources do
        [
            %{
                uri: "example://service/info",
                name: "service-info",
                title: "Service info",
                description: "Name, version and the active configuration profiles of the service",
                mimeType: "application/json"
            }
        ]
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def resource_templates do
        [
            %{
                uriTemplate: "example://examples/{id}",
                name: "example",
                title: "An example",
                description: "One example of the caller's tenant",
                mimeType: "application/json"
            }
        ]
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def read_resource("example://service/info" = uri, _context) do
        info = %{name: "example_service", version: version(), profiles: profiles()}
        {:ok, [%{uri: uri, mimeType: "application/json", text: JSON.encode!(info)}]}
    end

    def read_resource("example://examples/" <> id = uri, context) do
        with {:ok, tenant_id} <- tenant(context),
             %Example{} = example <- Examples.get(tenant_id, id) do
            {:ok,
             [%{uri: uri, mimeType: "application/json", text: JSON.encode!(Example.to_view(example))}]}
        else
            _no_tenant_or_example -> {:error, :not_found}
        end
    end

    def read_resource(_uri, _context), do: {:error, :not_found}

    @impl SetmyInfo.Boot.Mcp.Server
    def prompts do
        [
            %{
                name: "review_examples",
                title: "Review the examples",
                description: "Asks the model to review the tenant's examples for clarity and duplicates",
                arguments: [
                    %{
                        name: "focus",
                        description: "What to look at, e.g. spelling or duplicates",
                        required: false
                    }
                ]
            }
        ]
    end

    @impl SetmyInfo.Boot.Mcp.Server
    def get_prompt("review_examples", arguments, context) do
        with {:ok, tenant_id} <- tenant(context) do
            views =
                tenant_id |> Examples.list() |> Enum.take(@list_limit) |> Enum.map(&Example.to_view/1)

            focus = Map.get(arguments, "focus") || "clarity and duplicates"

            {:ok,
             %{
                 description: "Review of #{length(views)} examples",
                 messages: [
                     %{
                         role: "user",
                         content: %{
                             type: "text",
                             text: "Review these examples. Focus on #{focus}. Suggest concrete changes."
                         }
                     },
                     %{
                         role: "user",
                         content: %{
                             type: "resource",
                             resource: %{
                                 uri: "example://examples",
                                 mimeType: "application/json",
                                 text: JSON.encode!(views)
                             }
                         }
                     }
                 ]
             }}
        end
    end

    def get_prompt(_name, _arguments, _context), do: {:error, :not_found}

    defp tenant(%{principal: %{tenant_id: tenant_id}})
         when is_binary(tenant_id) and tenant_id != "", do: {:ok, tenant_id}

    defp tenant(_context),
        do: {:error, "Your token has no tenant; ask for a token with a tenantId claim."}

    defp errors(changeset) do
        changeset
        |> Web.changeset_errors()
        |> Enum.map_join("; ", fn {field, messages} -> "#{field} #{Enum.join(messages, ", ")}" end)
    end

    defp version, do: :example_service |> Application.spec(:vsn) |> to_string()

    defp profiles, do: Configuration.loaded!(:example_service).profiles_list || []
end
