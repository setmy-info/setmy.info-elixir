defmodule SetmyInfo.Boot.ConfigurationTest do
    @moduledoc """
    Integration tier (ADR-0031: files and environment variables): the layers of
    `SetmyInfo.Boot.Configuration.load/3` in their order - file, profile file,
    placeholder, environment variable, CLI option.
    """

    use ExUnit.Case, async: false

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Repo

    @moduletag :integration
    @moduletag :tmp_dir

    @app :boot_configuration_test
    @variables ["SMI_PROFILES", "SMI_SERVER_PORT", "BOOT_TEST_SECRET"]

    setup %{tmp_dir: dir} do
        File.write!(Path.join(dir, "application.yaml"), """
        application:
            name: boot-test
        smi:
            server:
                port: 8141
                host: base
            security:
                jwt:
                    secret: ""
        """)

        File.write!(Path.join(dir, "application-ci.yaml"), """
        smi:
            server:
                host: ci
            security:
                jwt:
                    secret: "${BOOT_TEST_SECRET}"
        """)

        saved = Map.new(@variables, &{&1, System.get_env(&1)})
        Enum.each(@variables, &System.delete_env/1)

        on_exit(fn ->
            Enum.each(saved, fn
                {name, nil} -> System.delete_env(name)
                {name, value} -> System.put_env(name, value)
            end)
        end)

        %{opts: [config_paths: [dir]]}
    end

    test "the base file alone, with the local profile active", %{opts: opts} do
        config = Configuration.load(@app, [], opts)

        assert config.profiles_list == ["local"]
        assert Configuration.get(@app, "smi.server.port") == 8141
        assert Configuration.get(@app, ["smi", "server", "host"]) == "base"
        assert Configuration.get(@app, "smi.server.missing", :default) == :default
    end

    test "profile file, placeholder, environment variable and CLI option, each over the one before",
         %{opts: opts} do
        System.put_env("SMI_PROFILES", "ci")
        System.put_env("BOOT_TEST_SECRET", "from-the-environment")
        System.put_env("SMI_SERVER_PORT", "8142")

        Configuration.load(@app, [], opts)

        assert Configuration.get(@app, "smi.server.host") == "ci"
        assert Configuration.get(@app, "smi.security.jwt.secret") == "from-the-environment"
        assert Configuration.get(@app, "smi.server.port") == 8142

        Configuration.load(@app, ["--smi-server-port", "8143", "--smi-profiles", "local"], opts)

        assert Configuration.get(@app, "smi.server.port") == 8143
        assert Configuration.get(@app, "smi.server.host") == "base"
    end

    test "fetch!/2 raises for an absent or empty value", %{opts: opts} do
        Configuration.load(@app, [], opts)

        assert Configuration.fetch!(@app, "application.name") == "boot-test"

        assert_raise ArgumentError, ~r/smi.security.jwt.secret is not configured/, fn ->
            Configuration.fetch!(@app, "smi.security.jwt.secret")
        end

        assert_raise ArgumentError, ~r/smi.nothing is not configured/, fn ->
            Configuration.fetch!(@app, ["smi", "nothing"])
        end
    end

    test "an app whose configuration is not loaded" do
        assert_raise ArgumentError, ~r/not loaded/, fn ->
            Configuration.get(:boot_never_loaded, "smi")
        end
    end

    test "resources_path/1 is the app's priv/resources" do
        assert Configuration.resources_path(:boot) ==
                 Path.join(Application.app_dir(:boot), "priv/resources")
    end

    test "the directory of an SQLite file is created", %{tmp_dir: dir} do
        database = Path.join([dir, "deeper", "service.db"])

        assert Repo.create_database_directory!(database) == :ok
        assert File.dir?(Path.dirname(database))
    end
end
