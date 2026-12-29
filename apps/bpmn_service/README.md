# bpmn_service

BPMN processes as a service: the REST API and the pages of the engine [`bpmn`](../bpmn/README.md), built on `boot`
and [`bpmn_starter`](../bpmn_starter/README.md). It is multi-user and multi-tenant: the JWT's roles allow a call, and
its `tenantId` selects the processes. Port `8143`, in the Erlang/Elixir block of hosts-ports. PostgreSQL only.

## Run

The `local` profile expects a local PostgreSQL with the database `bpmn_service`, owned by `bpmn_service_owner`
(password `bpmn_service_owner`, used for the migrations), and the user `bpmn_service` (password `bpmn_service`, used
for the rows). Then:

```sh
SMI_PROFILES=local mix run --no-halt     # in apps/bpmn_service
smi-jwt-create --roles user,admin --tenant t1
```

Open <http://127.0.0.1:8143/> and paste the token into the **Token** field. It is kept in sessionStorage, so in this
tab only. Swagger UI is at `/swagger-ui.html` and the OpenAPI document at `/v3/api-docs` (`local`, `dev`). The
example process `approval` (`priv/bpmn/approval.bpmn`) has a review task, an Elixir worker (`greeting`) and a CLI
step (`echo`).

Other profiles (`dev`, `test`, `prelive`, `live`) take the database host, the passwords and the JWT secret from
`BPMN_SERVICE_DB_HOSTNAME`, `BPMN_SERVICE_DB_PASSWORD`, `BPMN_SERVICE_DB_OWNER_PASSWORD` and `BPMN_SERVICE_JWT_SECRET`.
The start fails when one of them is not set.

## Pages

One HTML, one CSS and one JS file (`priv/static`): Vue 3 and Vue Router from unpkg, pure-css from jsdelivr, hash
routes.

| Page           | Who     | What                                                                                                                                                       |
|----------------|---------|------------------------------------------------------------------------------------------------------------------------------------------------------------|
| Tasks          | `user`  | my open tasks: assigned to me or to one of my roles; an admin can show all of the tenant's                                                                 |
| Task           | `user`  | claim, give back, complete with its form (or JSON variables)                                                                                               |
| Processes      | `user`  | the definitions to start; business key and variables                                                                                                       |
| Instances      | `user`  | my instances (an admin: the tenant's), by status; one instance with its tasks, steps and variables; suspend, resume, terminate and step retry for an admin |
| Administration | `admin` | the engine's state; deploy a definition; prepare for shutdown, cancel it, shut down now                                                                    |

While the service prepares for a shutdown, a banner says so on every page and no new process can be started.

## REST

| Path               | What                                                                                          |
|--------------------|-----------------------------------------------------------------------------------------------|
| `/api/me`          | the caller (subject, tenant, roles, `admin`, `operator`) and the service's phase              |
| `/api/bpmn/...`    | definitions, instances, steps, tasks, engine: `SetmyInfo.BpmnService.Api` lists each route    |
| `/api/lifecycle`   | `GET` the phase; `POST prepare-shutdown` (`{"reason": "..."}`), `cancel-shutdown`, `shutdown` |
| `/actuator/health` | with the `db` and `bpmn` checks; liveness, readiness and info as in every service             |

Errors are JSON `{"error": ...}`: 401 no valid token, 403 not allowed or no tenant, 404 not found (also another
tenant's), 409 wrong state, 422 refused with the reason, 503 `not_accepting` while preparing for a shutdown.

## Shutdown

`SetmyInfo.Boot.Lifecycle` handles the stop for the whole service, in phases:

- `running`;
- `preparing_shutdown`: no new instances or steps, while running steps go on and tasks can be completed. It can be
  cancelled.
- `stopping`: on SIGTERM, a release `stop`, a Kubernetes rollout or `POST /api/lifecycle/shutdown`. It waits up to
  `smi.lifecycle.shutdownTimeout` for the running steps, then interrupts and saves the rest.

On the next start every unfinished process continues. A step interrupted mid-run runs again only if it is marked
resumable; otherwise it becomes an incident for an admin.

## Workers

`SetmyInfo.BpmnService.Workers.Greeting` is the example of an Elixir worker, registered in
`SetmyInfo.BpmnService.Application`. More are added there, or as `smi.bpmn.workers` in the YAML.

The CLI worker (type `cli`) is built in. It runs only commands listed in `smi.bpmn.cli.allowedCommands` (`echo` by
default, plus `smi-*` locally), and only from the service's own `priv/bpmn` files. Its headers are documented in
[`apps/bpmn/README.md`](../bpmn/README.md#cli-worker-type-cli).

## Tests

The integration and e2e tiers of the umbrella run on SQLite. This service is released (`mix release.all`) but not
started as a daemon by those tiers (`tested` in `config/apps.exs`), because it needs PostgreSQL. For the
same reason its router, API and application, and the engine's PostgreSQL modules, are in `skip_files` of the
umbrella's `coveralls.json`; the rest has unit tests.
