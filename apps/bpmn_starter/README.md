# bpmn_starter (Hex `setmy_info_bpmn_starter`)

The Spring Boot style starter of the BPMN engine [`bpmn`](../bpmn/README.md) for a service on `boot`, the way a
`*-spring-boot-starter` works: add the dependency, a few lines in the application and a YAML section, and the
engine runs with the service's database, configuration and shutdown.

It brings:

- the `bpmn_*` tables, as migrations that run with the service's own (PostgreSQL only: `jsonb`, text arrays, a GIN
  index);
- the engine's settings from `smi.bpmn` of the service's YAML, and Rodar's persistence in `bpmn_snapshots`;
- the engine's processes, which start after the repository;
- `SetmyInfo.BpmnStarter.Participant`, the engine's part in `SetmyInfo.Boot.Lifecycle`: prepare for shutdown, drain on
  stop;
- `actor/2`, which turns a token's `SetmyInfo.Boot.Security.Principal` into the engine's caller, and `health/0`, an
  actuator check.

## Use

```elixir
# mix.exs
{:bpmn_starter, in_umbrella: true}        # or {:setmy_info_bpmn_starter, "~> 1.10"}

# Application.start/2, after Configuration.load and Authentication.validate!
Repo.migrate!([SetmyInfo.BpmnStarter.migrations_path()])

children =
    [Repo] ++
        SetmyInfo.BpmnStarter.child_specs(:my_service, Repo, workers: %{"greeting" => MyService.Greeting}) ++
        [
            Endpoint.child_spec(:my_service, Router),
            {SetmyInfo.Boot.Lifecycle, otp_app: :my_service, participants: [SetmyInfo.BpmnStarter.Participant]}
        ]

# Router: the engine's caller of a request, and the lifecycle endpoints
actor = SetmyInfo.BpmnStarter.actor(principal, :my_service)
forward("/api/lifecycle", to: SetmyInfo.Boot.Lifecycle.Plug, init_opts: [otp_app: :my_service])
```

`SetmyInfo.Boot.Lifecycle` comes last in the children, so it stops first: on SIGTERM it drains the engine while the
endpoint still answers. [`bpmn_service`](../bpmn_service/README.md) is the complete example.

## Configuration

Every key with its default. Only keys present in a YAML file can be overridden from the environment or the CLI
(`SetmyInfo.Boot.Configuration`), so a service lists them in its `application.yaml`.

```yaml
smi:
    bpmn:
        definitionsPath: ""          # *.bpmn deployed at start, shared by every tenant; "": the app's priv/bpmn
        adminRoles: [admin]          # roles that administer the tenant's processes
        maxRunningSteps: 50          # steps running at the same time
        retryBackoff: 10000          # ms between attempts of a failed step
        maxVariablesBytes: 1000000   # JSON size of one instance's variables
        workers: {}                  # type: Module.Name, next to the built-in cli
        cli:
            allowedCommands: []      # commands CLI tasks may run: names, or prefixes like smi-*
            apiDefinitions: false    # may a tenant's deployed definition run commands?
            timeout: 60000           # ms, when a task sets none
    lifecycle:                       # SetmyInfo.Boot.Lifecycle
        shutdownTimeout: 30000       # ms a stop waits for running work
        roles: [admin]               # who may prepare a shutdown
        shutdownEndpoint:
            enabled: false           # POST /api/lifecycle/shutdown stops the service
```

On Kubernetes, `terminationGracePeriodSeconds` must be longer than `shutdownTimeout`. A `preStop` hook calling
`prepare-shutdown` is optional, since SIGTERM drains as well.
