defmodule SetmyInfo.BpmnService.OpenApi do
    @moduledoc """
    The OpenAPI 3.1 document of the REST API, served at `/v3/api-docs` and
    shown by Swagger UI at `/swagger-ui.html` (`SetmyInfo.Boot.ApiDocs`).
    Written by hand next to the routers (`SetmyInfo.BpmnService.Router`,
    `SetmyInfo.BpmnService.Api`): a route added there is added here.
    """

    @bearer [%{"bearerAuth" => []}]
    @statuses ["active", "suspended", "incident", "completed", "terminated", "failed"]

    @doc "The OpenAPI document, a JSON-ready map."
    @spec spec() :: map()
    def spec do
        %{
            "openapi" => "3.1.0",
            "info" => %{
                "title" => "bpmn_service",
                "version" => to_string(Application.spec(:bpmn_service, :vsn) || ""),
                "description" =>
                    "BPMN processes per tenant. A JWT bearer token: roles user or admin, the " <>
                        "tenantId claim selects the processes; admin deploys, suspends, resumes, " <>
                        "terminates and retries. The lifecycle endpoints are the whole service's."
            },
            "paths" => paths(),
            "components" => %{
                "securitySchemes" => %{
                    "bearerAuth" => %{"type" => "http", "scheme" => "bearer", "bearerFormat" => "JWT"}
                },
                "schemas" => schemas()
            }
        }
    end

    defp paths do
        %{
            "/api/me" => %{"get" => op("me", "The caller: subject, tenant, roles, admin", "Me")},
            "/api/bpmn/definitions" => %{
                "get" => op("definitions", "The newest version of each key", "Definitions"),
                "post" =>
                    op("definitions", "Deploy (admin): 201 new, 200 unchanged", "Definition",
                        body: "DeployInput"
                    )
            },
            "/api/bpmn/definitions/{id}" => %{
                "get" => op("definitions", "One definition with its XML", "Definition", id: "integer")
            },
            "/api/bpmn/instances" => %{
                "get" =>
                    op("instances", "The caller's (admin: the tenant's) instances", "Instances",
                        query: [{"status", @statuses}]
                    ),
                "post" =>
                    op("instances", "Start one; 503 while preparing a shutdown", "Instance",
                        body: "StartInput"
                    )
            },
            "/api/bpmn/instances/{id}" => %{
                "get" => op("instances", "With its steps and tasks", "InstanceDetail", id: "string")
            },
            "/api/bpmn/instances/{id}/suspend" => %{
                "post" => op("instances", "Suspend (admin)", "Instance", id: "string")
            },
            "/api/bpmn/instances/{id}/resume" => %{
                "post" => op("instances", "Resume (admin)", "Instance", id: "string")
            },
            "/api/bpmn/instances/{id}/terminate" => %{
                "post" => op("instances", "Terminate (admin)", "Instance", id: "string")
            },
            "/api/bpmn/steps/{id}/retry" => %{
                "post" => op("instances", "Retry a failed step (admin)", "Step", id: "integer")
            },
            "/api/bpmn/tasks" => %{
                "get" =>
                    op("tasks", "Open tasks; scope=all: the tenant's (admin)", "Tasks",
                        query: [{"scope", ["mine", "all"]}]
                    )
            },
            "/api/bpmn/tasks/{id}" => %{"get" => op("tasks", "One task", "Task", id: "string")},
            "/api/bpmn/tasks/{id}/claim" => %{
                "post" => op("tasks", "Take the task", "Task", id: "string")
            },
            "/api/bpmn/tasks/{id}/unclaim" => %{
                "post" => op("tasks", "Give the task back", "Task", id: "string")
            },
            "/api/bpmn/tasks/{id}/complete" => %{
                "post" =>
                    op("tasks", "Complete; the instance runs on", "Task",
                        id: "string",
                        body: "CompleteInput"
                    )
            },
            "/api/bpmn/engine" => %{"get" => op("engine", "The engine's state (admin)", "Object")},
            "/api/lifecycle" => %{
                "get" => op("lifecycle", "The phase and the work in progress", "Lifecycle")
            },
            "/api/lifecycle/prepare-shutdown" => %{
                "post" =>
                    op("lifecycle", "Accept no new work; what runs goes on", "Lifecycle",
                        body: "ReasonInput"
                    )
            },
            "/api/lifecycle/cancel-shutdown" => %{
                "post" => op("lifecycle", "Accept new work again", "Lifecycle")
            },
            "/api/lifecycle/shutdown" => %{
                "post" => op("lifecycle", "Stop, drained (202), when switched on", "Lifecycle")
            },
            "/actuator/health" => %{"get" => actuator("Health with the db and bpmn checks")},
            "/actuator/health/liveness" => %{"get" => actuator("Liveness")},
            "/actuator/health/readiness" => %{"get" => actuator("Readiness, as health")},
            "/actuator/info" => %{"get" => actuator("Name, version, git, profiles, runtime")}
        }
    end

    defp op(tag, summary, schema, opts \\ []) do
        parameters =
            Enum.map(Keyword.get_values(opts, :id), fn type ->
                %{"name" => "id", "in" => "path", "required" => true, "schema" => %{"type" => type}}
            end) ++
                Enum.map(Keyword.get(opts, :query, []), fn {name, values} ->
                    %{"name" => name, "in" => "query", "schema" => %{"type" => "string", "enum" => values}}
                end)

        operation = %{
            "tags" => [tag],
            "summary" => summary,
            "security" => @bearer,
            "parameters" => parameters,
            "responses" => %{
                "200" => %{
                    "description" => "OK",
                    "content" => %{"application/json" => %{"schema" => ref(schema)}}
                },
                "401" => error("No or an invalid token"),
                "403" => error("Not allowed, or no tenant"),
                "404" => error("Not found"),
                "409" => error("Not in a state for it"),
                "422" => error("Refused, the reason in error")
            }
        }

        case Keyword.get(opts, :body) do
            nil ->
                operation

            body ->
                Map.put(operation, "requestBody", %{
                    "required" => true,
                    "content" => %{"application/json" => %{"schema" => ref(body)}}
                })
        end
    end

    defp actuator(summary) do
        %{
            "tags" => ["actuator"],
            "summary" => summary,
            "responses" => %{"200" => %{"description" => "UP"}, "503" => %{"description" => "DOWN"}}
        }
    end

    defp error(description) do
        %{
            "description" => description,
            "content" => %{"application/json" => %{"schema" => ref("Error")}}
        }
    end

    defp ref(name), do: %{"$ref" => "#/components/schemas/#{name}"}

    defp schemas do
        %{
            "Object" => %{"type" => "object"},
            "Error" => object(%{"error" => string(), "message" => string()}),
            "Me" =>
                object(%{
                    "subject" => string(),
                    "tenantId" => string(),
                    "roles" => array(string()),
                    "admin" => %{"type" => "boolean"},
                    "operator" => %{"type" => "boolean"},
                    "phase" => string(),
                    "accepting" => %{"type" => "boolean"},
                    "apiDocs" => %{"type" => "boolean"}
                }),
            "Definition" =>
                object(%{
                    "id" => integer(),
                    "key" => string(),
                    "name" => string(),
                    "version" => integer(),
                    "shared" => %{"type" => "boolean"},
                    "source" => string(),
                    "xml" => string()
                }),
            "Definitions" => array(ref("Definition")),
            "Instance" =>
                object(%{
                    "id" => string(),
                    "definitionKey" => string(),
                    "definitionVersion" => integer(),
                    "businessKey" => string(),
                    "status" => string(),
                    "variables" => %{"type" => "object"},
                    "error" => string(),
                    "startedBy" => string(),
                    "startedAt" => string(),
                    "endedAt" => string()
                }),
            "Instances" => array(ref("Instance")),
            "InstanceDetail" => %{
                "allOf" => [
                    ref("Instance"),
                    object(%{"steps" => array(ref("Step")), "tasks" => array(ref("Task"))})
                ]
            },
            "Step" =>
                object(%{
                    "id" => integer(),
                    "elementId" => string(),
                    "name" => string(),
                    "worker" => string(),
                    "status" => string(),
                    "attempt" => integer(),
                    "retries" => integer(),
                    "error" => string()
                }),
            "Task" =>
                object(%{
                    "id" => string(),
                    "instanceId" => string(),
                    "elementId" => string(),
                    "name" => string(),
                    "assignee" => string(),
                    "candidateRoles" => array(string()),
                    "form" => array(%{"type" => "object"}),
                    "status" => string(),
                    "definitionKey" => string(),
                    "businessKey" => string()
                }),
            "Tasks" => array(ref("Task")),
            "Lifecycle" =>
                object(%{
                    "phase" => string(),
                    "accepting" => %{"type" => "boolean"},
                    "since" => string(),
                    "reason" => string(),
                    "participants" => %{"type" => "object"}
                }),
            "DeployInput" => object(%{"xml" => string()}),
            "StartInput" =>
                object(%{
                    "key" => string(),
                    "businessKey" => string(),
                    "variables" => %{"type" => "object"}
                }),
            "CompleteInput" => object(%{"variables" => %{"type" => "object"}}),
            "ReasonInput" => object(%{"reason" => string()})
        }
    end

    defp object(properties), do: %{"type" => "object", "properties" => properties}
    defp array(items), do: %{"type" => "array", "items" => items}
    defp string, do: %{"type" => "string"}
    defp integer, do: %{"type" => "integer"}
end
