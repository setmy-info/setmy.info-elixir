defmodule SetmyInfo.Boot.Configuration do
    @moduledoc """
    The configuration of a service, Spring Boot style, loaded once at start
    and read anywhere by path.

    `load/3` reads, with `SetmyInfo.Commons.Config.Application`, every layer
    in this order, each overriding the one before:

      1. `application.yaml` from the app's `priv/resources` (and the
         directories of `SMI_CONFIG_PATHS` / `--smi-config-paths`)
      2. `application-<profile>.yaml` of the active profiles: `local` by
         default, `SMI_PROFILES` or `--smi-profiles` (ADR-0042 names only)
      3. optional files of `SMI_OPTIONAL_CONFIG_FILES` / `--smi-optional-config-files`
      4. `${NAME}` placeholders in the files, from the environment; one that is
         not set or blank, and not overridden below, fails the start
      5. environment variables: `SMI_SERVER_PORT` for `smi.server.port`
      6. CLI options: `--smi-server-port 9000`

    Only keys under `smi` that exist in a file can be overridden: declare a
    key with its default in `application.yaml` to make it configurable.

    The result is kept per app in `:persistent_term` (read often, written
    once), so `get/3` is cheap enough for every request:

        Configuration.load(:my_service)
        Configuration.get(:my_service, "smi.server.port")
        Configuration.get(:my_service, ["smi", "security", "jwt", "issuer"], "")
    """

    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig
    alias SetmyInfo.Commons.String.Operations

    @type path :: String.t() | [String.t()]

    @doc """
    Loads the configuration of `app` from `argv` (default `System.argv/0`)
    and keeps it for `get/3`. `opts` are those of
    `SetmyInfo.Commons.Config.Application.init/3`; `:config_paths` defaults to
    the app's `priv/resources`. Raises, naming the variables, when a `${NAME}`
    placeholder has no value.
    """
    @spec load(atom(), [String.t()], keyword()) :: ApplicationConfig.t()
    def load(app, argv \\ System.argv(), opts \\ []) do
        opts = Keyword.put_new_lazy(opts, :config_paths, fn -> [resources_path(app)] end)
        config = ApplicationConfig.init(argv, nil, opts)
        resolved!(app, config.merged_configuration)
        put(app, config)
        config
    end

    defp resolved!(app, configuration) do
        case unresolved(configuration, []) do
            [] ->
                :ok

            missing ->
                names = Enum.map_join(missing, ", ", fn {name, path} -> "#{name} (#{path})" end)
                raise ArgumentError, "#{app}: environment variables not set: #{names}"
        end
    end

    @doc "The directory of `app`'s configuration files: `priv/resources`."
    @spec resources_path(atom()) :: Path.t()
    def resources_path(app), do: Application.app_dir(app, "priv/resources")

    @doc """
    Keeps `config` as `app`'s configuration, replacing a loaded one. For
    tests, which build a configuration without files.
    """
    @spec put(atom(), ApplicationConfig.t()) :: :ok
    def put(app, %ApplicationConfig{} = config), do: :persistent_term.put({__MODULE__, app}, config)

    @doc "`app`'s loaded configuration. Raises when `load/3` has not run."
    @spec loaded!(atom()) :: ApplicationConfig.t()
    def loaded!(app) do
        case :persistent_term.get({__MODULE__, app}, nil) do
            nil -> raise ArgumentError, "the configuration of #{inspect(app)} is not loaded"
            config -> config
        end
    end

    @doc """
    The value at `path` - `"smi.server.port"` or `["smi", "server", "port"]` -
    or `default` when it is absent or `null`.
    """
    @spec get(atom(), path(), term()) :: term()
    def get(app, path, default \\ nil),
        do: ApplicationConfig.get(loaded!(app), split(path), default)

    @doc "The value at `path`. Raises when it is absent, `null` or an empty string."
    @spec fetch!(atom(), path()) :: term()
    def fetch!(app, path) do
        case get(app, path) do
            value when value in [nil, ""] ->
                raise ArgumentError, "#{join(path)} is not configured for #{inspect(app)}"

            value ->
                value
        end
    end

    # Every `${NAME}` still in the merged configuration: {name, path of the setting}.
    defp unresolved(map, path) when is_map(map),
        do: Enum.flat_map(map, fn {key, value} -> unresolved(value, [to_string(key) | path]) end)

    defp unresolved(list, path) when is_list(list), do: Enum.flat_map(list, &unresolved(&1, path))

    defp unresolved(text, path) when is_binary(text) do
        for name <- Operations.find_named_placeholders(text),
            do: {name, path |> Enum.reverse() |> Enum.join(".")}
    end

    defp unresolved(_value, _path), do: []

    defp split(path) when is_binary(path), do: String.split(path, ".")
    defp split(path) when is_list(path), do: path

    defp join(path) when is_binary(path), do: path
    defp join(path) when is_list(path), do: Enum.join(path, ".")
end
