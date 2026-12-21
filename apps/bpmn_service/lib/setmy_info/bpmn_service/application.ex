defmodule SetmyInfo.BpmnService.Application do
    @moduledoc """
    Starts the BPMN service, in the order Spring Boot does:

      1. the configuration: `priv/resources/application.yaml` and the active
         profiles' files, the environment and the CLI;
      2. checks that fail the start instead of the first request (the JWT secret);
      3. the migrations - the engine's `bpmn_*` tables of `bpmn_starter` -
         under the migration credentials;
      4. the repository, the engine (`SetmyInfo.BpmnStarter.child_specs/3`),
         the HTTP endpoint on `smi.server.port`, and last the lifecycle
         (`SetmyInfo.Boot.Lifecycle`), which therefore stops first: a stop
         drains the engine while the endpoint still answers.

    Nothing starts where serving is off (the test VM, another app's
    release), the same switch as the other services of the umbrella.
    """

    use Application

    require Logger

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Lifecycle
    alias SetmyInfo.Boot.Security.Authentication
    alias SetmyInfo.BpmnService.Repo
    alias SetmyInfo.BpmnService.Router
    alias SetmyInfo.BpmnService.Workers.Greeting
    alias SetmyInfo.BpmnStarter
    alias SetmyInfo.BpmnStarter.Participant
    alias SetmyInfo.Commons.Web.Endpoint

    @app :bpmn_service

    @impl Application
    def start(_type, _args) do
        children = if serve?(), do: boot(), else: []

        Supervisor.start_link(children,
            strategy: :one_for_one,
            name: SetmyInfo.BpmnService.Supervisor
        )
    end

    defp boot do
        config = Configuration.load(@app)
        Logger.info("#{@app} profiles: #{Enum.join(config.profiles_list, ", ")}")

        Application.put_env(@app, :port, Configuration.fetch!(@app, "smi.server.port"))
        Authentication.validate!(@app)
        Repo.migrate!([BpmnStarter.migrations_path()])

        [Repo] ++
            BpmnStarter.child_specs(@app, Repo, workers: %{"greeting" => Greeting}) ++
            [
                Endpoint.child_spec(@app, Router),
                {Lifecycle, otp_app: @app, participants: [Participant]}
            ]
    end

    defp serve?, do: Application.get_env(@app, :serve, true)
end
