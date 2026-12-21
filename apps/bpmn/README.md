# bpmn (Hex `setmy_info_bpmn`)

A BPMN engine for many users and tenants, on [Rodar](https://hex.pm/packages/rodar) as the executor and PostgreSQL as
the store. Rodar runs the diagram; this library keeps everything around it: definitions, instances, their variables,
every service step and every user task. The process state is saved too, so a restarted service continues each process
where it waited.

This library has no supervision tree of its own and no configuration file. A service gets both from
[`bpmn_starter`](../bpmn_starter/README.md), and [`bpmn_service`](../bpmn_service/README.md) is a service built on it.

## Model

| Table              | Schema                             | What                                                                                                                    |
|--------------------|------------------------------------|-------------------------------------------------------------------------------------------------------------------------|
| `bpmn_definitions` | `SetmyInfo.Bpmn.Schema.Definition` | the BPMN XML, versioned per `key` (the process id); `tenant_id` null = shared by every tenant (the service's own files) |
| `bpmn_instances`   | `SetmyInfo.Bpmn.Schema.Instance`   | a running or ended process: status, variables, business key, who started it                                             |
| `bpmn_steps`       | `SetmyInfo.Bpmn.Schema.Step`       | one run of a service task: worker, attempts, input, output, error, the node it ran on                                   |
| `bpmn_tasks`       | `SetmyInfo.Bpmn.Schema.Task`       | a user task: assignee, candidate roles, form, the variables it was completed with                                       |
| `bpmn_snapshots`   | `SetmyInfo.Bpmn.Schema.Snapshot`   | Rodar's saved process state (`Rodar.Persistence`)                                                                       |

Every row has `tenant_id`, the `tenantId` claim of the caller's JWT. A tenant sees only its own instances and tasks,
and the shared definitions next to its own. Instance statuses: `active`, `suspended`, `incident` (a step failed past
its retries), `completed`, `terminated`, `failed`.

## API

`SetmyInfo.Bpmn` is the whole interface. Every call takes the caller, a `SetmyInfo.Bpmn.Actor`: subject, `tenant_id`,
roles and `admin`.

| Function                                                                     | Who         | What                                                               |
|------------------------------------------------------------------------------|-------------|--------------------------------------------------------------------|
| `definitions/1`, `definition/2`                                              | user        | the definitions a tenant may start                                 |
| `deploy/2`                                                                   | admin       | a tenant's own definition; a new version only when the XML changed |
| `start/4`                                                                    | user        | a new instance of the newest version of a key                      |
| `instances/2`, `instance/2`                                                  | user        | own instances (an admin: the tenant's), with steps and tasks       |
| `tasks/2`, `task/2`                                                          | user        | open tasks assigned to the caller or to one of its roles           |
| `claim/2`, `unclaim/2`, `complete/3`                                         | user        | work on a task; completing it continues the instance               |
| `suspend/2`, `resume/2`, `terminate/2`, `retry/2`                            | admin       | operate instances and failed steps                                 |
| `status/0`, `prepare_shutdown/0`, `cancel_shutdown/0`, `drain/1`, `health/0` | the service | the engine's lifecycle                                             |

## Writing processes

Diagrams from the Camunda Modeler (Camunda 8 / Zeebe or Camunda 7 extension elements) work as they are:

- **Service task**: `zeebe:taskDefinition type="..." retries="3"` (or `camunda:topic`), and its settings as
  `zeebe:taskHeaders` (or `camunda:properties`). The type picks the worker.
- **User task**: `zeebe:assignmentDefinition assignee="..." candidateGroups="user,admin"` (or the `camunda:`
  attributes).
  Candidate groups are JWT roles. Without either, every user of the tenant may take it. A form is
  `camunda:formData` with `camunda:formField id label type defaultValue`.
- `${name}` in a header, an assignee or a candidate group is the instance variable `name` (`${order.id}` for nested
  values). A leading FEEL `=` is ignored.

An instance's variables are its start variables plus every task's and step's output. A step gets them all and adds
its own. Variables named `bpmn_*` belong to the engine and are never shown. One instance may keep at most
`maxVariablesBytes` of JSON.

## Workers

A worker runs a service task's step. It implements `SetmyInfo.Bpmn.Worker`, a single `execute/1` that receives a
`SetmyInfo.Bpmn.Job` (headers, variables, attempt) and returns `{:ok, output}`, `{:error, reason}` or
`{:bpmn_error, code, message}`. A raised exception counts as an error. The service registers its workers per type in
the starter's configuration.

Steps run asynchronously under the engine, at most `maxRunningSteps` at a time. A failed step is retried after
`retryBackoff` milliseconds, up to its `retries`. Past that, the instance becomes an `incident`, and an admin retries
the step once the cause is fixed. A task header `async: "false"` runs a short step inline instead.

### CLI worker (type `cli`)

It runs a command through `setmy_info_executor`, without a shell. One generic worker covers any CLI tool, script or
deployment command.

| Header                              | What                                                                                          |
|-------------------------------------|-----------------------------------------------------------------------------------------------|
| `command`                           | the program; it must be in `cli.allowedCommands` (a name, or a prefix like `smi-*`)           |
| `args`                              | a JSON array (`["report", "${orderId}"]`) or a shell-like string; `${...}` per argument       |
| `env`                               | a JSON object of environment variables, `${...}` in the values                                |
| `cd`, `timeout`, `successExitCodes` | working directory, milliseconds, a JSON array (default `[0]`)                                 |
| `input` / `inputVariable`           | text, or a variable as JSON, written to a private temporary file whose path is `${inputFile}` |
| `outputVariable`                    | where the output goes (default `<taskId>_output`, at most 64 KB); `<taskId>_exit_status` too  |

Only the service's own definition files (`definitionsPath`) may run commands. A tenant's deployed definition may not,
unless `cli.apiDefinitions` is `true`.

## Shutdown and recovery

- **Prepare** (`prepare_shutdown/0`): no new instances (`{:error, :not_accepting}`) and no new steps. Running steps
  finish, and users still complete tasks.
- **Stop** (the supervisor's shutdown, i.e. SIGTERM, a deploy or a scale-down): the engine waits for the running
  steps, marks the rest `interrupted` and saves every loaded process.
- **Start**: the shared definitions are deployed and steps left `running` on this node are marked `interrupted`.
  Every unfinished instance is reloaded. Each interrupted step runs again if it is *resumable* (task header
  `resumable: "true"`, or the worker's `resumable?/0`). If not, its instance becomes an `incident` for an admin to
  check and retry: a step that may have half-run is never repeated blindly.

The stop itself is handled generically by `SetmyInfo.Boot.Lifecycle` (in `boot`), with this engine as one participant.

## Known limits

Rodar 1.4 is young; these points are worth checking with its next versions:

- Process state is saved with `Rodar.Process.dehydrate/1` and loaded with `rehydrate/1`. Timers and message waits
  inside a saved process are as durable as Rodar makes them.
- A worker's `{:bpmn_error, ...}` from an asynchronous step is treated as an error with retries. It does not reach a
  boundary error event; use `async: "false"` for that.
- All Rodar calls are in `SetmyInfo.Bpmn.Engine`, so an API change of Rodar is fixed there.
- One active node per database is the tested setup: steps record their node, but no lease prevents two nodes from
  running the same instance.
