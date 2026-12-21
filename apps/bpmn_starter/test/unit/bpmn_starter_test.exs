defmodule SetmyInfo.BpmnStarterTest do
    use ExUnit.Case, async: false

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.BpmnStarter
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Workers.Cli
    alias SetmyInfo.BpmnStarter.Participant
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    # A real app: the default definitions path is the app's priv/bpmn.
    @app :bpmn_starter
    @custom :bpmn_starter_custom_test
    @bad :bpmn_starter_bad_test

    setup_all do
        Configuration.put(@app, %ApplicationConfig{merged_configuration: %{}, profiles_list: []})

        Configuration.put(@custom, %ApplicationConfig{
            merged_configuration: %{
                "smi" => %{
                    "bpmn" => %{
                        "adminRoles" => ["boss"],
                        "definitionsPath" => "/srv/bpmn",
                        "maxRunningSteps" => 5,
                        "retryBackoff" => 0,
                        "workers" => %{"shell" => "SetmyInfo.Bpmn.Workers.Cli"},
                        "cli" => %{"allowedCommands" => ["git", 7], "apiDefinitions" => true}
                    }
                }
            },
            profiles_list: []
        })

        Configuration.put(@bad, %ApplicationConfig{
            merged_configuration: %{
                "smi" => %{
                    "bpmn" => %{"definitionsPath" => "/srv", "workers" => %{"x" => "No.Such.Worker"}}
                }
            },
            profiles_list: []
        })

        :ok
    end

    test "the migrations come with the starter" do
        path = BpmnStarter.migrations_path()
        assert File.dir?(path)
        assert path |> File.ls!() |> Enum.any?(&String.ends_with?(&1, "_create_bpmn_tables.exs"))
    end

    test "an actor is an admin by the default admin role" do
        principal = %Principal{subject: "ann", tenant_id: "t1", roles: ["user", "admin"]}
        actor = BpmnStarter.actor(principal, @app)

        assert actor.subject == "ann"
        assert actor.tenant_id == "t1"
        assert actor.admin

        user = BpmnStarter.actor(%{principal | roles: ["user"]}, @app)
        refute user.admin
    end

    test "smi.bpmn.adminRoles names the admin roles" do
        assert BpmnStarter.admin_roles(@custom) == ["boss"]
        principal = %Principal{subject: "bob", tenant_id: "t1", roles: ["boss"]}
        assert BpmnStarter.actor(principal, @custom).admin
    end

    test "configures the engine from the YAML, defaults where a value is missing or wrong" do
        assert BpmnStarter.child_specs(@custom, __MODULE__) == [SetmyInfo.Bpmn.Supervisor]

        config = Config.get()
        assert config.repo == __MODULE__
        assert config.definitions_path == "/srv/bpmn"
        assert config.max_running_steps == 5
        assert config.retry_backoff == 10_000
        assert config.workers == %{"shell" => Cli}
        assert config.cli_allowed_commands == ["git"]
        assert config.cli_api_definitions
        assert Application.get_env(:rodar, :persistence)[:auto_dehydrate]

        BpmnStarter.configure!(@app, __MODULE__, workers: %{"own" => Cli})
        assert Config.get().workers == %{"own" => Cli}
        assert Config.get().definitions_path == Application.app_dir(@app, "priv/bpmn")
        assert BpmnStarter.admin_roles(@app) == ["admin"]
    end

    test "a worker that is not a module fails the start" do
        assert_raise ArgumentError, ~r/not a module/, fn ->
            BpmnStarter.configure!(@bad, __MODULE__)
        end
    end

    test "the participant is named bpmn" do
        assert Participant.name() == "bpmn"
    end
end
