defmodule SetmyInfo.Boot.OpenApi do
    @moduledoc """
    The parts every service's OpenAPI 3.1 document has in common, for the map
    given to `SetmyInfo.Boot.ApiDocs.open_api/3`: the frame with the bearer
    token and the actuator paths, and short forms of responses.

        OpenApi.document(:my_service,
            description: "Orders per tenant.",
            paths: %{"/api/orders" => %{"get" => list()}},
            schemas: %{"Order" => %{"type" => "object"}}
        )
    """

    @doc """
    The document of `app`, its version included. Options: `:title` (the app's
    name by default), `:description`, `:paths` and `:schemas`; the actuator
    paths and the schema `Error` are added.
    """
    @spec document(atom(), keyword()) :: map()
    def document(app, opts) do
        %{
            "openapi" => "3.1.0",
            "info" => %{
                "title" => Keyword.get(opts, :title, Atom.to_string(app)),
                "version" => to_string(Application.spec(app, :vsn) || ""),
                "description" => Keyword.get(opts, :description, "")
            },
            "paths" => Map.merge(actuator_paths(), Keyword.get(opts, :paths, %{})),
            "components" => %{
                "securitySchemes" => %{
                    "bearerAuth" => %{"type" => "http", "scheme" => "bearer", "bearerFormat" => "JWT"}
                },
                "schemas" => Map.merge(%{"Error" => error_schema()}, Keyword.get(opts, :schemas, %{}))
            }
        }
    end

    @doc "The `security` of an operation that needs a bearer token."
    @spec bearer() :: [map()]
    def bearer, do: [%{"bearerAuth" => []}]

    @doc "A JSON response, or request body, of `schema`."
    @spec json(String.t(), map()) :: map()
    def json(description, schema),
        do: %{
            "description" => description,
            "content" => %{"application/json" => %{"schema" => schema}}
        }

    @doc ~s(An error response: `{"error": "..."}`.)
    @spec error(String.t()) :: map()
    def error(description), do: json(description, ref("Error"))

    @doc "A reference to the schema `name` of the document."
    @spec ref(String.t()) :: map()
    def ref(name), do: %{"$ref" => "#/components/schemas/#{name}"}

    defp error_schema,
        do: %{"type" => "object", "properties" => %{"error" => %{"type" => "string"}}}

    defp actuator_paths do
        down = %{"503" => json("DOWN", %{"type" => "object"})}

        %{
            "/actuator/health" => actuator("Health with every check", down),
            "/actuator/health/liveness" => actuator("Liveness", %{}),
            "/actuator/health/readiness" => actuator("Readiness, as health", down),
            "/actuator/info" => actuator("Name, version, git, profiles, runtime", %{})
        }
    end

    defp actuator(summary, responses) do
        %{
            "get" => %{
                "tags" => ["actuator"],
                "summary" => summary,
                "responses" => Map.put(responses, "200", json("UP", %{"type" => "object"}))
            }
        }
    end
end
