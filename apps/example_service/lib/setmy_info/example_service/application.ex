defmodule SetmyInfo.ExampleService.Application do
    @moduledoc """
    Starts the example service, in the order Spring Boot does:

      1. the configuration: `priv/resources/application.yaml` and the active
         profiles' files, the environment and the CLI (`SetmyInfo.Boot.Configuration`);
      2. checks that fail the start instead of the first request (the JWT secret);
      3. the database migrations, under the migration credentials;
      4. the repository and the HTTP endpoint (REST and GraphQL), on
         `smi.server.port`.

    Nothing starts where serving is off - in the test VM (`config/test.exs`)
    and in another app's release (`config/runtime.exs`) - the same switch the
    demo apps use. The integration and e2e tiers run against this app's own
    release, started by the tiers' pre step (the umbrella's lifecycle.exs).
    """

    use Application

    require Logger

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Authentication
    alias SetmyInfo.Commons.Web.Endpoint
    alias SetmyInfo.ExampleService.Repo
    alias SetmyInfo.ExampleService.Router

    @app :example_service

    @impl Application
    def start(_type, _args) do
        children = if serve?(), do: boot(), else: []

        Supervisor.start_link(children,
            strategy: :one_for_one,
            name: SetmyInfo.ExampleService.Supervisor
        )
    end

    defp boot do
        config = Configuration.load(@app)
        Logger.info("#{@app} profiles: #{Enum.join(config.profiles_list, ", ")}")

        # The port is the service's configuration (smi.server.port, SMI_SERVER_PORT); bind
        # address, TLS and timeouts are the machine's, from config/runtime.exs, as for every
        # endpoint of the umbrella.
        Application.put_env(@app, :port, Configuration.fetch!(@app, "smi.server.port"))
        Authentication.validate!(@app)
        Repo.migrate!()

        [Repo, Endpoint.child_spec(@app, Router)]
    end

    defp serve?, do: Application.get_env(@app, :serve, true)
end
