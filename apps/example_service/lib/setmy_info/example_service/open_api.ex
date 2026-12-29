defmodule SetmyInfo.ExampleService.OpenApi do
    @moduledoc """
    The OpenAPI 3.1 document of the REST API, served at `/v3/api-docs` and
    shown by Swagger UI at `/swagger-ui.html` (`SetmyInfo.Boot.ApiDocs`).
    Written by hand next to the router: a route added there is added here.
    """

    import SetmyInfo.Boot.OpenApi, only: [bearer: 0, document: 2, error: 1, json: 2, ref: 1]

    @doc "The OpenAPI document, a JSON-ready map."
    @spec spec() :: map()
    def spec do
        document(:example_service,
            description:
                "Examples per tenant. A JWT bearer token: roles user or admin read, admin writes; " <>
                    "the tenantId claim selects the rows. GraphQL is at /graphql, its UI at /graphiql.",
            paths: %{
                "/api/public/hello" => %{"get" => hello()},
                "/api/examples" => %{"get" => list(), "post" => create()},
                "/api/examples/{id}" => %{"get" => get()}
            },
            schemas: %{
                "Example" => %{
                    "type" => "object",
                    "required" => ["id", "text"],
                    "properties" => %{
                        "id" => %{"type" => "integer"},
                        "text" => %{"type" => "string", "maxLength" => 512},
                        "insertedAt" => %{"type" => ["string", "null"], "format" => "date-time"}
                    }
                },
                "ExampleInput" => %{
                    "type" => "object",
                    "required" => ["text"],
                    "properties" => %{
                        "text" => %{"type" => "string", "minLength" => 1, "maxLength" => 512}
                    }
                },
                "ValidationErrors" => %{
                    "type" => "object",
                    "properties" => %{
                        "errors" => %{
                            "type" => "object",
                            "additionalProperties" => %{"type" => "array", "items" => %{"type" => "string"}}
                        }
                    }
                }
            }
        )
    end

    defp hello do
        %{
            "tags" => ["public"],
            "summary" => "A plain request and response, without a token",
            "parameters" => [%{"name" => "name", "in" => "query", "schema" => %{"type" => "string"}}],
            "responses" => %{
                "200" =>
                    json("Greeting", %{
                        "type" => "object",
                        "properties" => %{"message" => %{"type" => "string"}}
                    })
            }
        }
    end

    defp list do
        %{
            "tags" => ["examples"],
            "summary" => "The tenant's examples (user, admin)",
            "security" => bearer(),
            "responses" =>
                Map.merge(denied(), %{
                    "200" => json("Examples", %{"type" => "array", "items" => ref("Example")})
                })
        }
    end

    defp get do
        %{
            "tags" => ["examples"],
            "summary" => "One of the tenant's examples (user, admin)",
            "security" => bearer(),
            "parameters" => [
                %{"name" => "id", "in" => "path", "required" => true, "schema" => %{"type" => "integer"}}
            ],
            "responses" =>
                Map.merge(denied(), %{
                    "200" => json("Example", ref("Example")),
                    "404" => error("Not the tenant's")
                })
        }
    end

    defp create do
        %{
            "tags" => ["examples"],
            "summary" => "Creates an example in the tenant (admin)",
            "security" => bearer(),
            "requestBody" => %{
                "required" => true,
                "content" => %{"application/json" => %{"schema" => ref("ExampleInput")}}
            },
            "responses" =>
                Map.merge(denied(), %{
                    "201" => json("Created", ref("Example")),
                    "400" => error("Not JSON"),
                    "422" => json("Invalid", ref("ValidationErrors"))
                })
        }
    end

    defp denied do
        %{
            "401" => error("No or an invalid token"),
            "403" => error("No role or no tenant (no_tenant)")
        }
    end
end
