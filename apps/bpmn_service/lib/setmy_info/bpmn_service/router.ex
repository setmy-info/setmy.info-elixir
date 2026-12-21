defmodule SetmyInfo.BpmnService.Router do
    @moduledoc """
    The HTTP API and pages of the BPMN service, `Plug.Router` (ADR-0046):

    | Method | Path                 | Roles          | Answer                                  |
    |--------|----------------------|----------------|-----------------------------------------|
    | GET    | `/actuator/health`, `/actuator/health/liveness`, `/actuator/health/readiness`, `/actuator/info` | public | probes (`db`, `bpmn`), build info |
    | GET    | `/`, `/index.html`, `/app.css`, `/app.js` | public | the page: tasklist, processes, administration |
    | GET    | `/api/me`            | any token      | the caller (subject, tenant, roles, `admin`, `operator`) and the service's `phase` |
    | *      | `/api/bpmn/...`      | `user`/`admin` | the engine, see `SetmyInfo.BpmnService.Api` |
    | *      | `/api/lifecycle/...` | `smi.lifecycle.roles` | prepare for shutdown, see `SetmyInfo.Boot.Lifecycle.Plug` |
    | GET    | `/v3/api-docs`, `/swagger-ui.html` | public, when switched on | OpenAPI, Swagger UI |

    Every API call needs a JWT bearer token (`SetmyInfo.Boot.Security.Authentication`):
    its roles allow the call, its `tenantId` selects the processes.
    """

    use Plug.Router
    use Plug.ErrorHandler

    import SetmyInfo.Boot.Web, only: [authorized: 3, json: 3]

    alias Plug.Conn.Status
    alias SetmyInfo.Boot.Actuator
    alias SetmyInfo.Boot.ApiDocs
    alias SetmyInfo.Boot.Lifecycle
    alias SetmyInfo.BpmnService.OpenApi
    alias SetmyInfo.BpmnStarter

    require Actuator

    # The page is Vue 3 and pure-css from their CDNs (pinned versions), with its templates
    # in the HTML: Vue compiles them in the browser, which needs 'unsafe-eval'. Nothing
    # else comes from elsewhere, and the page writes no HTML itself (no v-html).
    @page_csp "default-src 'self'; script-src 'self' 'unsafe-eval' https://unpkg.com; " <>
                "style-src 'self' https://cdn.jsdelivr.net; img-src 'self' data:; " <>
                "connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; " <>
                "frame-ancestors 'none'"

    plug(Plug.RequestId)
    plug(Plug.Logger)
    plug(SetmyInfo.Commons.Web.SecurityHeaders)

    plug(Plug.Static,
        at: "/",
        from: {:bpmn_service, "priv/static"},
        only: ~w(index.html app.css app.js),
        headers: %{"content-security-policy" => @page_csp}
    )

    plug(SetmyInfo.Boot.Security.Authentication, otp_app: :bpmn_service)
    plug(SetmyInfo.Boot.Security.Revocation, otp_app: :bpmn_service)
    # A definition's XML is posted as JSON: 2 MB of XML and its escaping.
    plug(Plug.Parsers,
        parsers: [:json],
        pass: ["application/json"],
        json_decoder: JSON,
        length: 3_000_000
    )

    plug(:match)
    plug(:dispatch)

    forward("/actuator",
        to: Actuator,
        init_opts: [
            otp_app: :bpmn_service,
            git: Actuator.git(),
            checks: [
                db: {SetmyInfo.BpmnService.Repo, :health, []},
                bpmn: {SetmyInfo.BpmnStarter, :health, []}
            ]
        ]
    )

    get "/" do
        conn |> put_resp_header("location", "/index.html") |> send_resp(302, "")
    end

    get "/v3/api-docs" do
        ApiDocs.open_api(conn, :bpmn_service, OpenApi.spec())
    end

    get "/swagger-ui.html" do
        ApiDocs.swagger_ui(conn, :bpmn_service)
    end

    get "/api/me" do
        authorized(conn, [], fn principal ->
            actor = BpmnStarter.actor(principal, :bpmn_service)
            operator_roles = Lifecycle.Plug.roles(:bpmn_service)

            json(conn, 200, %{
                subject: principal.subject,
                tenantId: principal.tenant_id,
                roles: principal.roles,
                admin: actor.admin,
                operator: Enum.any?(operator_roles, &(&1 in principal.roles)),
                phase: Atom.to_string(Lifecycle.phase()),
                accepting: Lifecycle.accepting?(),
                apiDocs: ApiDocs.enabled?(:bpmn_service, "smi.apiDocs.enabled")
            })
        end)
    end

    forward("/api/bpmn", to: SetmyInfo.BpmnService.Api)

    forward("/api/lifecycle", to: Lifecycle.Plug, init_opts: [otp_app: :bpmn_service])

    match _ do
        json(conn, 404, %{error: "not_found"})
    end

    @impl Plug.ErrorHandler
    def handle_errors(conn, _error) do
        json(conn, conn.status, %{error: Status.reason_phrase(conn.status)})
    end
end
