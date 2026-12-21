defmodule SetmyInfo.BpmnStarter do
    @moduledoc """
    Spring Boot style starter of the BPMN engine (`SetmyInfo.Bpmn`) for a
    service on `SetmyInfo.Boot`: what a `*-spring-boot-starter` does - the
    dependency plus a few lines, and the engine runs with the service's
    database, configuration and shutdown.

        # mix.exs
        {:bpmn_starter, in_umbrella: true}

        # the service's Application.start/2
        config = Configuration.load(:my_service)
        Authentication.validate!(:my_service)
        Repo.migrate!([BpmnStarter.migrations_path()])

        children =
            [Repo] ++
                BpmnStarter.child_specs(:my_service, Repo) ++
                [
                    Endpoint.child_spec(:my_service, Router),
                    {Lifecycle, otp_app: :my_service, participants: [BpmnStarter.Participant]}
                ]

    and the `smi.bpmn` and `smi.lifecycle` sections in `application.yaml`
    (the README of this app has them with their defaults). In the router,
    `actor/2` turns the token's principal into the engine's caller.

    It brings:

      * the `bpmn_*` tables: `migrations_path/0`, run with the service's own
        migrations under the migration credentials (`SetmyInfo.Boot.Repo`);
      * the engine's settings from the service's YAML (`configure!/3`) and
        Rodar's persistence in those tables;
      * the engine's processes (`child_specs/3`), after the repository;
      * the engine's part in the shutdown: `SetmyInfo.BpmnStarter.Participant`
        for `SetmyInfo.Boot.Lifecycle`.
    """

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Bpmn
    alias SetmyInfo.Bpmn.Actor
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Persistence.SnapshotStore

    @doc "The directory of the `bpmn_*` migrations, for `MyService.Repo.migrate!/1`."
    @spec migrations_path() :: Path.t()
    def migrations_path, do: Application.app_dir(:bpmn_starter, "priv/repo/migrations")

    @doc """
    The engine's processes for the service `app` with the repository
    `repo` (a `SetmyInfo.Boot.Repo` or a plain `Ecto.Repo`), configured by
    `configure!/3`. `opts`: `:workers`, worker type => module, over those of
    the YAML.
    """
    @spec child_specs(atom(), module(), keyword()) :: [Supervisor.child_spec() | module()]
    def child_specs(app, repo, opts \\ []) do
        configure!(app, repo, opts)
        [Bpmn.Supervisor]
    end

    @doc """
    Sets the engine's settings (`SetmyInfo.Bpmn.Config`) from `app`'s
    loaded configuration:

        smi:
            bpmn:
                definitionsPath: ""      # *.bpmn deployed at start; "": the app's priv/bpmn
                adminRoles: [admin]
                maxRunningSteps: 50
                retryBackoff: 10000      # ms
                maxVariablesBytes: 1000000
                workers: {}              # type: Module.Name
                cli:
                    allowedCommands: []  # git, smi-*, ...
                    apiDefinitions: false
                    timeout: 60000       # ms

    and points Rodar's persistence at the `bpmn_snapshots` table.
    """
    @spec configure!(atom(), module(), keyword()) :: Config.t()
    def configure!(app, repo, opts \\ []) do
        Application.put_env(:rodar, :persistence, adapter: SnapshotStore, auto_dehydrate: true)

        Config.put(
            repo: ecto_repo(repo),
            definitions_path: definitions_path(app),
            max_running_steps: positive(app, "maxRunningSteps", 50),
            retry_backoff: positive(app, "retryBackoff", 10_000),
            max_variables_bytes: positive(app, "maxVariablesBytes", 1_000_000),
            workers: Map.merge(workers(app), Map.new(Keyword.get(opts, :workers, %{}))),
            cli_allowed_commands: strings(get(app, "cli.allowedCommands", [])),
            cli_api_definitions: get(app, "cli.apiDefinitions", false) == true,
            cli_timeout: positive(app, "cli.timeout", 60_000)
        )
    end

    @doc """
    The engine's caller of a request: the token's subject, tenant and roles;
    an admin when it has one of `smi.bpmn.adminRoles` (default `admin`).
    """
    @spec actor(Principal.t(), atom()) :: Actor.t()
    def actor(%Principal{} = principal, app) do
        %Actor{
            subject: principal.subject,
            tenant_id: principal.tenant_id,
            roles: principal.roles,
            admin: Enum.any?(admin_roles(app), &(&1 in principal.roles))
        }
    end

    @doc "The roles that administer a tenant's processes: `smi.bpmn.adminRoles`."
    @spec admin_roles(atom()) :: [String.t()]
    def admin_roles(app) do
        case strings(get(app, "adminRoles", ["admin"])) do
            [] -> ["admin"]
            roles -> roles
        end
    end

    @doc "`:ok` while the engine runs: an actuator check, `{SetmyInfo.BpmnStarter, :health, []}`."
    @spec health() :: :ok | :error
    def health, do: Bpmn.health()

    # A SetmyInfo.Boot.Repo forwards to the repository of its adapter; the engine needs the
    # repository itself (update_all, delete_all).
    defp ecto_repo(repo) do
        if Code.ensure_loaded?(repo) and function_exported?(repo, :repo, 0),
            do: repo.repo(),
            else: repo
    end

    defp definitions_path(app) do
        case get(app, "definitionsPath", "") do
            path when is_binary(path) and path != "" -> path
            _default -> Application.app_dir(app, "priv/bpmn")
        end
    end

    defp workers(app) do
        case get(app, "workers", %{}) do
            workers when is_map(workers) -> Map.new(workers, &worker!/1)
            _none -> %{}
        end
    end

    defp worker!({type, name}), do: {to_string(type), module!(name)}

    # Only a module that exists: no atom is made from the configuration.
    defp module!(name) do
        module = if is_binary(name), do: existing_module(name)

        if module && Code.ensure_loaded?(module),
            do: module,
            else: raise(ArgumentError, "smi.bpmn.workers: #{inspect(name)} is not a module")
    end

    defp existing_module(name) do
        Module.safe_concat([name])
    rescue
        ArgumentError -> nil
    end

    defp positive(app, path, default) do
        case get(app, path, default) do
            value when is_integer(value) and value > 0 -> value
            _not_positive -> default
        end
    end

    defp strings(values) when is_list(values), do: Enum.filter(values, &is_binary/1)
    defp strings(_not_a_list), do: []

    defp get(app, path, default), do: Configuration.get(app, "smi.bpmn." <> path, default)
end
