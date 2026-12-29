defmodule SetmyInfo.Boot.ConfigurationUnsetTest do
    @moduledoc """
    Fail fast: a `${NAME}` placeholder of a configuration file without a value
    in the environment does not get past `Configuration.load/3`.
    """

    use ExUnit.Case, async: false

    alias SetmyInfo.Boot.Configuration

    @moduletag :integration
    @moduletag :tmp_dir

    @app :boot_configuration_unset_test
    @variables ["BOOT_UNSET_TEST_PASSWORD", "BOOT_UNSET_TEST_HOST", "SMI_DATASOURCE_PASSWORD"]

    setup %{tmp_dir: dir} do
        File.write!(Path.join(dir, "application.yaml"), """
        smi:
            datasource:
                password: "${BOOT_UNSET_TEST_PASSWORD}"
            hosts:
                - "http://${BOOT_UNSET_TEST_HOST}/"
        """)

        clear = fn -> Enum.each(@variables, &System.delete_env/1) end
        clear.()
        on_exit(clear)
        %{load: fn -> Configuration.load(@app, [], config_paths: [dir]) end}
    end

    test "unset variables fail the load, each named with its setting", %{load: load} do
        error = assert_raise ArgumentError, load
        assert error.message =~ "BOOT_UNSET_TEST_PASSWORD (smi.datasource.password)"
        assert error.message =~ "BOOT_UNSET_TEST_HOST (smi.hosts)"
    end

    test "a blank variable is not set", %{load: load} do
        System.put_env("BOOT_UNSET_TEST_HOST", "db1")
        System.put_env("BOOT_UNSET_TEST_PASSWORD", " ")
        error = assert_raise ArgumentError, load
        assert error.message =~ "BOOT_UNSET_TEST_PASSWORD"
        refute error.message =~ "BOOT_UNSET_TEST_HOST"
    end

    test "loads with the variables, or with the setting overridden", %{load: load} do
        System.put_env("BOOT_UNSET_TEST_HOST", "db1")
        System.put_env("BOOT_UNSET_TEST_PASSWORD", "one")
        load.()
        assert Configuration.get(@app, "smi.datasource.password") == "one"
        assert Configuration.get(@app, "smi.hosts") == ["http://db1/"]

        System.delete_env("BOOT_UNSET_TEST_PASSWORD")
        System.put_env("SMI_DATASOURCE_PASSWORD", "two")
        load.()
        assert Configuration.get(@app, "smi.datasource.password") == "two"
    end
end
