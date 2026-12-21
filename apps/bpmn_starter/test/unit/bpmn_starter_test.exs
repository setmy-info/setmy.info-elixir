defmodule SetmyInfo.BpmnStarterTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.BpmnStarter
    alias SetmyInfo.BpmnStarter.Participant
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @app :bpmn_starter_test
    @custom :bpmn_starter_custom_test

    setup_all do
        Configuration.put(@app, %ApplicationConfig{merged_configuration: %{}, profiles_list: []})

        Configuration.put(@custom, %ApplicationConfig{
            merged_configuration: %{"smi" => %{"bpmn" => %{"adminRoles" => ["boss"]}}},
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

    test "the participant is named bpmn" do
        assert Participant.name() == "bpmn"
    end
end
