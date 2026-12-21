defmodule SetmyInfo.BpmnService.Api do
    @moduledoc """
    The REST API of the BPMN engine, under `/api/bpmn`. Every call needs a
    token with the role `user` or `admin` and a `tenantId`; the engine
    (`SetmyInfo.Bpmn`) limits it to that tenant and checks what needs an
    admin (`smi.bpmn.adminRoles`).

    | Method | Path                          | Who   | Answer                                         |
    |--------|-------------------------------|-------|------------------------------------------------|
    | GET    | `/definitions`                | user  | the definitions to start, newest version of each key |
    | GET    | `/definitions/:id`            | user  | one, with its XML                              |
    | POST   | `/definitions`                | admin | `{"xml": "..."}`: 201 a new version, 200 unchanged |
    | GET    | `/instances?status=active`    | user  | its instances (an admin: the tenant's), newest first |
    | POST   | `/instances`                  | user  | `{"key": "approval", "businessKey": "...", "variables": {}}`: 201 |
    | GET    | `/instances/:id`              | user  | the instance with its `steps` and `tasks`      |
    | POST   | `/instances/:id/suspend`, `/resume`, `/terminate` | admin | the instance              |
    | POST   | `/steps/:id/retry`            | admin | the step, pending again                        |
    | GET    | `/tasks?scope=all`            | user  | its open tasks (`scope=all`: the tenant's, admin) |
    | GET    | `/tasks/:id`                  | user  | one task                                       |
    | POST   | `/tasks/:id/claim`, `/unclaim` | user | the task                                       |
    | POST   | `/tasks/:id/complete`         | user  | `{"variables": {}}`: the task; the instance runs on |
    | GET    | `/engine`                     | admin | the engine's state: running steps, counts      |

    Errors: 401/403 for the token, 404 not found (also another tenant's),
    409 not in a state for it, 422 refused (the reason in `error`), 503
    while the service prepares for a shutdown (no new instances).
    """

    use Plug.Router

    import SetmyInfo.Boot.Web, only: [authorized: 3, json: 3]

    alias SetmyInfo.Bpmn
    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Step
    alias SetmyInfo.Bpmn.Schema.Task
    alias SetmyInfo.BpmnStarter

    @app :bpmn_service
    @roles ["user", "admin"]

    plug(:match)
    plug(:dispatch)

    get "/definitions" do
        with_actor(conn, fn actor ->
            json(conn, 200, actor |> Bpmn.definitions() |> Enum.map(&Definition.to_view/1))
        end)
    end

    get "/definitions/:id" do
        with_actor(conn, fn actor ->
            answer(conn, Bpmn.definition(actor, id), &Definition.to_view(&1, xml: true))
        end)
    end

    post "/definitions" do
        with_actor(conn, fn actor ->
            case {actor.admin, conn.body_params} do
                {false, _body} ->
                    error(conn, :forbidden)

                {true, %{"xml" => xml}} when is_binary(xml) ->
                    case Bpmn.deploy(actor, xml) do
                        {:ok, definition, :created} -> json(conn, 201, Definition.to_view(definition))
                        {:ok, definition, :unchanged} -> json(conn, 200, Definition.to_view(definition))
                        {:error, reason} -> error(conn, reason)
                    end

                {true, _body} ->
                    error(conn, "the body must be {\"xml\": \"<the BPMN XML>\"}")
            end
        end)
    end

    get "/instances" do
        with_actor(conn, fn actor ->
            instances = Bpmn.instances(actor, status: status_param(conn.query_params["status"]))
            json(conn, 200, Enum.map(instances, &Instance.to_view/1))
        end)
    end

    post "/instances" do
        with_actor(conn, fn actor ->
            case conn.body_params do
                %{"key" => key} = body when is_binary(key) ->
                    business_key = text_or_nil(body["businessKey"])
                    variables = map_or_empty(body["variables"])
                    answer(conn, Bpmn.start(actor, key, business_key, variables), &Instance.to_view/1, 201)

                _no_key ->
                    error(conn, "the body must name the definition: {\"key\": \"...\"}")
            end
        end)
    end

    get "/instances/:id" do
        with_actor(conn, fn actor ->
            case Bpmn.instance(actor, id) do
                {:ok, instance, steps, tasks} ->
                    view =
                        instance
                        |> Instance.to_view()
                        |> Map.put(:steps, Enum.map(steps, &Step.to_view/1))
                        |> Map.put(:tasks, Enum.map(tasks, &Task.to_view/1))

                    json(conn, 200, view)

                {:error, reason} ->
                    error(conn, reason)
            end
        end)
    end

    post "/instances/:id/suspend" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.suspend(actor, id), &Instance.to_view/1) end)
    end

    post "/instances/:id/resume" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.resume(actor, id), &Instance.to_view/1) end)
    end

    post "/instances/:id/terminate" do
        with_actor(conn, fn actor ->
            answer(conn, Bpmn.terminate(actor, id), &Instance.to_view/1)
        end)
    end

    post "/steps/:id/retry" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.retry(actor, id), &Step.to_view/1) end)
    end

    get "/tasks" do
        with_actor(conn, fn actor ->
            scope = if conn.query_params["scope"] == "all", do: :all, else: :mine
            json(conn, 200, actor |> Bpmn.tasks(scope: scope) |> Enum.map(&Task.to_view/1))
        end)
    end

    get "/tasks/:id" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.task(actor, id), &Task.to_view/1) end)
    end

    post "/tasks/:id/claim" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.claim(actor, id), &Task.to_view/1) end)
    end

    post "/tasks/:id/unclaim" do
        with_actor(conn, fn actor -> answer(conn, Bpmn.unclaim(actor, id), &Task.to_view/1) end)
    end

    post "/tasks/:id/complete" do
        with_actor(conn, fn actor ->
            variables = map_or_empty(conn.body_params["variables"])
            answer(conn, Bpmn.complete(actor, id, variables), &Task.to_view/1)
        end)
    end

    get "/engine" do
        with_actor(conn, fn actor ->
            if actor.admin, do: json(conn, 200, Bpmn.status()), else: error(conn, :forbidden)
        end)
    end

    match _ do
        json(conn, 404, %{error: "not_found"})
    end

    defp with_actor(conn, fun) do
        authorized(conn, @roles, fn
            %{tenant_id: nil} -> json(conn, 403, %{error: "no_tenant"})
            principal -> fun.(BpmnStarter.actor(principal, @app))
        end)
    end

    defp answer(conn, result, view, status \\ 200)
    defp answer(conn, {:ok, value}, view, status), do: json(conn, status, view.(value))
    defp answer(conn, {:error, reason}, _view, _status), do: error(conn, reason)

    defp error(conn, :not_found), do: json(conn, 404, %{error: "not_found"})
    defp error(conn, :forbidden), do: json(conn, 403, %{error: "forbidden"})
    defp error(conn, :invalid_state), do: json(conn, 409, %{error: "invalid_state"})

    defp error(conn, :not_accepting),
        do: json(conn, 503, %{error: "not_accepting", message: "the service prepares for a shutdown"})

    defp error(conn, reason) when is_binary(reason), do: json(conn, 422, %{error: reason})

    # Only the statuses there are: no atom is made from the request.
    defp status_param(status) when is_binary(status),
        do: Enum.find(Instance.statuses(), &(Atom.to_string(&1) == status))

    defp status_param(_absent), do: nil

    defp text_or_nil(text) when is_binary(text) and text != "", do: String.slice(text, 0, 255)
    defp text_or_nil(_absent), do: nil

    defp map_or_empty(%{} = map), do: map
    defp map_or_empty(_absent), do: %{}
end
