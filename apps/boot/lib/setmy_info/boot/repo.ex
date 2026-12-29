defmodule SetmyInfo.Boot.Repo do
    @moduledoc """
    An Ecto repository whose database is chosen by the configuration of the
    running profile, as a Spring Boot datasource is: PostgreSQL in `dev`,
    `test`, `prelive` and `live`, SQLite on a developer machine and in CI
    (`local`, `ci`), where it plays the role H2 plays for Spring Boot.

        defmodule MyService.Repo do
            use SetmyInfo.Boot.Repo, otp_app: :my_service
        end

    An Ecto adapter is fixed at compile time and a profile is chosen at start,
    so `use` defines two repositories, `MyService.Repo.Postgres` and
    `MyService.Repo.SQLite3`, and `MyService.Repo` itself forwards the usual
    calls (`all/2`, `get/3`, `insert/2`, `transaction/2`, ...) to the one of
    `smi.datasource.adapter`. The service depends on both adapters
    (`postgrex`, `ecto_sqlite3`); migrations must work on both, which the Ecto
    migration DSL does.

    ## Configuration

        smi:
            datasource:
                adapter: postgres
                hostname: localhost
                port: 5432
                database: my_service
                username: my_service
                password: ""
                poolSize: 10
            migration:
                enabled: true
                datasource:
                    username: my_service_owner
                    password: ""

    For SQLite only `adapter: sqlite3`, `database` (a file, its directory is
    created) and `poolSize` count. PostgreSQL needs `hostname`, `database`,
    `username` and `password`, and a migration `username` its own `password`:
    without one of them the service does not start (`validate!/1`).

    ## Migrations

    `migrate!/0` runs the app's `priv/repo/migrations` on a separate,
    temporary instance of the repository, with `smi.migration.datasource`
    over `smi.datasource`: the schema owner creates the tables and the
    service itself runs with a user that has rights on rows only - Spring
    Boot's `spring.liquibase.*` next to `spring.datasource.*`. Call it at
    start, before the repository is supervised; `enabled: false` skips it.

    A starter that brings tables of its own (`bpmn_starter`) has its own
    migrations directory; `migrate!/1` takes it as an extra path, so both
    run in one go, in version order, recorded in the same `schema_migrations`.
    """

    alias Ecto.Adapters.SQL
    alias SetmyInfo.Boot.Configuration

    @datasource "smi.datasource"
    @migration_datasource "smi.migration.datasource"

    @postgres_settings [
        "smi.datasource.hostname",
        "smi.datasource.database",
        "smi.datasource.username",
        "smi.datasource.password"
    ]

    @options [
        {"hostname", :hostname},
        {"port", :port},
        {"database", :database},
        {"username", :username},
        {"password", :password},
        {"poolSize", :pool_size}
    ]

    defmacro __using__(opts) do
        otp_app = Keyword.fetch!(opts, :otp_app)

        quote do
            @otp_app unquote(otp_app)

            defmodule Postgres do
                @moduledoc false
                use Ecto.Repo, otp_app: unquote(otp_app), adapter: Ecto.Adapters.Postgres

                @impl Ecto.Repo
                def init(_context, config),
                    do: {:ok, unquote(__MODULE__).init_config(unquote(otp_app), config)}
            end

            defmodule SQLite3 do
                @moduledoc false
                use Ecto.Repo, otp_app: unquote(otp_app), adapter: Ecto.Adapters.SQLite3

                @impl Ecto.Repo
                def init(_context, config) do
                    config = unquote(__MODULE__).init_config(unquote(otp_app), config)
                    unquote(__MODULE__).create_database_directory!(config[:database])
                    {:ok, config}
                end
            end

            @doc "The repository of the configured adapter."
            @spec repo() :: module()
            def repo, do: unquote(__MODULE__).repo(__MODULE__, @otp_app)

            @doc "Supervises the repository of the configured adapter."
            @spec child_spec(keyword()) :: Supervisor.child_spec()
            def child_spec(opts) do
                :ok = unquote(__MODULE__).validate!(@otp_app)
                repo().child_spec(opts)
            end

            @doc """
            Runs the migrations under the migration credentials, see `SetmyInfo.Boot.Repo`:
            the app's own and those of `extra_paths` (a starter's, such as
            `SetmyInfo.BpmnStarter.migrations_path/0`).
            """
            @spec migrate!([Path.t()]) :: [integer()]
            def migrate!(extra_paths \\ []),
                do: unquote(__MODULE__).migrate!(repo(), @otp_app, extra_paths)

            @doc "`:ok` when the database answers, `:error` otherwise: the actuator's db check."
            @spec health() :: :ok | :error
            def health, do: unquote(__MODULE__).health(repo())

            @doc "`c:Ecto.Repo.all/2` of the configured repository."
            def all(queryable, opts \\ []), do: repo().all(queryable, opts)

            @doc "`c:Ecto.Repo.one/2` of the configured repository."
            def one(queryable, opts \\ []), do: repo().one(queryable, opts)

            @doc "`c:Ecto.Repo.get/3` of the configured repository."
            def get(queryable, id, opts \\ []), do: repo().get(queryable, id, opts)

            @doc "`c:Ecto.Repo.get_by/3` of the configured repository."
            def get_by(queryable, clauses, opts \\ []), do: repo().get_by(queryable, clauses, opts)

            @doc "`c:Ecto.Repo.insert/2` of the configured repository."
            def insert(struct_or_changeset, opts \\ []), do: repo().insert(struct_or_changeset, opts)

            @doc "`c:Ecto.Repo.update/2` of the configured repository."
            def update(changeset, opts \\ []), do: repo().update(changeset, opts)

            @doc "`c:Ecto.Repo.delete/2` of the configured repository."
            def delete(struct_or_changeset, opts \\ []), do: repo().delete(struct_or_changeset, opts)

            @doc "`c:Ecto.Repo.preload/3` of the configured repository."
            def preload(structs, preloads, opts \\ []), do: repo().preload(structs, preloads, opts)

            @doc "`c:Ecto.Repo.transact/2` of the configured repository."
            def transact(fun_or_multi, opts \\ []), do: repo().transact(fun_or_multi, opts)
        end
    end

    @doc """
    The repository of `facade` (`MyService.Repo`) for the adapter configured
    for `app`: `MyService.Repo.Postgres` or `MyService.Repo.SQLite3`.
    """
    @spec repo(module(), atom()) :: module()
    def repo(facade, app) do
        case Configuration.get(app, @datasource <> ".adapter") do
            "postgres" ->
                Module.concat(facade, Postgres)

            "sqlite3" ->
                Module.concat(facade, SQLite3)

            other ->
                raise ArgumentError,
                      "smi.datasource.adapter must be postgres or sqlite3, got: #{inspect(other)}"
        end
    end

    @doc """
    The repository's `init/2`: the Ecto options of `smi.datasource` over
    `config`, and then of each extra section `config[:datasource_sections]`
    names (`migrate!/2` passes the migration datasource). The configuration
    wins over Ecto's defaults (`pool_size: 10`).
    """
    @spec init_config(atom(), keyword()) :: keyword()
    def init_config(app, config) do
        {sections, config} = Keyword.pop(config, :datasource_sections, [])

        [@datasource | sections]
        |> Enum.map(&options(Configuration.get(app, &1, %{})))
        |> Enum.reduce(config, &Keyword.merge(&2, &1))
    end

    @doc """
    The Ecto options of one datasource section (a map of the YAML): the keys
    of `SetmyInfo.Boot.Repo` with a value, empty strings and `null` left out.
    """
    @spec options(map()) :: keyword()
    def options(section) when is_map(section) do
        for {name, key} <- @options, value = section[name], value != "", do: {key, value}
    end

    def options(_section), do: []

    @doc """
    Raises, naming them, when settings that PostgreSQL cannot do without are
    missing in `app`'s configuration. SQLite needs no host and no user.
    """
    @spec validate!(atom()) :: :ok
    def validate!(app) do
        if Configuration.get(app, @datasource <> ".adapter") == "postgres",
            do: require_settings!(app, @postgres_settings ++ migration_settings(app)),
            else: :ok
    end

    # Without a user of their own the migrations run as the user of the datasource.
    defp migration_settings(app) do
        enabled? = Configuration.get(app, "smi.migration.enabled", true)

        if enabled? and not blank?(Configuration.get(app, @migration_datasource <> ".username")),
            do: [@migration_datasource <> ".password"],
            else: []
    end

    defp require_settings!(app, settings) do
        case Enum.filter(settings, &blank?(Configuration.get(app, &1))) do
            [] -> :ok
            missing -> raise ArgumentError, "#{app}: PostgreSQL needs #{Enum.join(missing, ", ")}"
        end
    end

    defp blank?(value), do: value |> to_string() |> String.trim() == ""

    @doc """
    `:ok` when `repo` answers `SELECT 1`, `:error` when it fails, is not
    started or does not answer in 5 seconds.
    """
    @spec health(module()) :: :ok | :error
    def health(repo) do
        case SQL.query(repo, "SELECT 1", [], timeout: 5_000) do
            {:ok, _result} -> :ok
            {:error, _error} -> :error
        end
    rescue
        _error -> :error
    catch
        :exit, _reason -> :error
    end

    @doc "Creates the directory of an SQLite database file, unless it is in memory."
    @spec create_database_directory!(String.t() | nil) :: :ok
    def create_database_directory!(database) when database in [nil, ":memory:"], do: :ok
    def create_database_directory!(database), do: database |> Path.dirname() |> File.mkdir_p!()

    @doc """
    Runs `app`'s `priv/repo/migrations` and the directories of `extra_paths`
    up on a temporary instance of `repo` started with the migration
    datasource. Returns the versions run; `[]` when `smi.migration.enabled`
    is `false`.
    """
    @spec migrate!(module(), atom(), [Path.t()]) :: [integer()]
    def migrate!(repo, app, extra_paths \\ []) do
        :ok = validate!(app)

        if Configuration.get(app, "smi.migration.enabled", true) do
            {:ok, pid} = repo.start_link(name: nil, datasource_sections: [@migration_datasource])
            paths = [Application.app_dir(app, "priv/repo/migrations") | extra_paths]

            try do
                Ecto.Migrator.run(repo, paths, :up,
                    all: true,
                    dynamic_repo: pid,
                    log: :info
                )
            after
                Supervisor.stop(pid)
            end
        else
            []
        end
    end
end
