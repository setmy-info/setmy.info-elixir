defmodule SetmyInfo.Boot.RepoTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Repo
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    defp put_config(app, smi),
        do: Configuration.put(app, %ApplicationConfig{merged_configuration: %{"smi" => smi}})

    describe "options/1" do
        test "maps the YAML keys to Ecto options, leaving out empty values" do
            section = %{
                "adapter" => "postgres",
                "hostname" => "db1",
                "port" => 5432,
                "database" => "example",
                "username" => "app",
                "password" => "",
                "poolSize" => 3
            }

            assert Repo.options(section) == [
                     hostname: "db1",
                     port: 5432,
                     database: "example",
                     username: "app",
                     pool_size: 3
                   ]
        end

        test "a missing section has no options" do
            assert Repo.options(%{}) == []
            assert Repo.options(nil) == []
        end
    end

    describe "init_config/2" do
        setup do
            put_config(:boot_repo_init, %{
                "datasource" => %{
                    "database" => "db",
                    "username" => "app",
                    "password" => "secret",
                    "poolSize" => 4
                },
                "migration" => %{"datasource" => %{"username" => "owner", "password" => ""}}
            })
        end

        test "the datasource wins over Ecto's defaults and keeps the rest" do
            config =
                Repo.init_config(:boot_repo_init,
                    otp_app: :boot_repo_init,
                    pool_size: 10,
                    timeout: 15_000
                )

            assert config[:pool_size] == 4
            assert config[:username] == "app"
            assert config[:timeout] == 15_000
            assert config[:otp_app] == :boot_repo_init
        end

        test "extra sections go over the datasource, their empty values do not" do
            config =
                Repo.init_config(:boot_repo_init, datasource_sections: ["smi.migration.datasource"])

            assert config[:username] == "owner"
            assert config[:password] == "secret"
            refute Keyword.has_key?(config, :datasource_sections)
        end
    end

    describe "validate!/1" do
        @datasource %{
            "adapter" => "postgres",
            "hostname" => "db1",
            "database" => "example",
            "username" => "app",
            "password" => "secret"
        }

        test "PostgreSQL does not start without its host, database, user or password" do
            put_config(:boot_repo_valid, %{"datasource" => @datasource})
            assert Repo.validate!(:boot_repo_valid) == :ok

            for name <- ["hostname", "database", "username", "password"], value <- [nil, "", " "] do
                put_config(:boot_repo_missing, %{"datasource" => Map.put(@datasource, name, value)})

                error = assert_raise ArgumentError, fn -> Repo.validate!(:boot_repo_missing) end
                assert error.message =~ "PostgreSQL needs smi.datasource.#{name}"

                assert_raise ArgumentError, fn ->
                    Repo.migrate!(MyService.Repo.Postgres, :boot_repo_missing)
                end
            end
        end

        test "a migration user needs its password, unless migrations are off" do
            migration = %{"datasource" => %{"username" => "owner", "password" => ""}}
            put_config(:boot_repo_owner, %{"datasource" => @datasource, "migration" => migration})

            assert_raise ArgumentError, ~r/smi.migration.datasource.password/, fn ->
                Repo.validate!(:boot_repo_owner)
            end

            off = Map.put(migration, "enabled", false)
            put_config(:boot_repo_owner, %{"datasource" => @datasource, "migration" => off})
            assert Repo.validate!(:boot_repo_owner) == :ok
        end

        test "SQLite needs none of them" do
            put_config(:boot_repo_file, %{"datasource" => %{"adapter" => "sqlite3"}})
            assert Repo.validate!(:boot_repo_file) == :ok
        end
    end

    describe "repo/2" do
        test "selects the repository of the configured adapter" do
            put_config(:boot_repo_postgres, %{"datasource" => %{"adapter" => "postgres"}})
            put_config(:boot_repo_sqlite, %{"datasource" => %{"adapter" => "sqlite3"}})

            assert Repo.repo(MyService.Repo, :boot_repo_postgres) == MyService.Repo.Postgres
            assert Repo.repo(MyService.Repo, :boot_repo_sqlite) == MyService.Repo.SQLite3
        end

        test "raises for another adapter" do
            put_config(:boot_repo_other, %{"datasource" => %{"adapter" => "h2"}})

            assert_raise ArgumentError, ~r/postgres or sqlite3, got: "h2"/, fn ->
                Repo.repo(MyService.Repo, :boot_repo_other)
            end
        end
    end

    describe "migrate!/2" do
        test "does nothing when migrations are disabled" do
            put_config(:boot_repo_no_migration, %{"migration" => %{"enabled" => false}})
            assert Repo.migrate!(MyService.Repo.Postgres, :boot_repo_no_migration) == []
        end
    end

    describe "create_database_directory!/1" do
        test "an in-memory database or none needs no directory" do
            assert Repo.create_database_directory!(":memory:") == :ok
            assert Repo.create_database_directory!(nil) == :ok
        end
    end

    test "health/1 is :error for a repository that is not running" do
        assert Repo.health(SetmyInfo.Boot.RepoTest.NotStarted) == :error
    end
end
