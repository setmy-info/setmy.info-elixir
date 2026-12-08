defmodule SetmyInfo.DemoModuleA.Application do
    @moduledoc """
    OTP application and supervision tree for `demo_module_a`.

    Supervises one Cowboy endpoint serving the app's `priv/web` demo page on
    the port configured in `config/config.exs` (HTTP now, HTTPS prepared:
    see `config/runtime.exs`). Because this is the app's
    `mod:` callback, the endpoint is running for anything that starts the
    application - `iex -S mix` and `mix run --no-halt` alike - except the test
    VM, where `config/test.exs` turns serving off. The integration
    and e2e tiers run with `--no-start` against this app's own OTP release,
    started by the tiers' pre step (`mix server.start`, see the umbrella's
    lifecycle.exs); see `config/runtime.exs` for why only the release's own app
    serves there.
    """

    use Application

    alias SetmyInfo.Commons.Web.Endpoint

    @impl Application
    def start(_type, _args) do
        children =
            if serve?() do
                # Port, bind address, scheme (HTTP or HTTPS), TLS files and
                # timeouts all come from config - config/config.exs, then
                # config/runtime.exs - see SetmyInfo.Commons.Web.Endpoint.
                [Endpoint.child_spec(:demo_module_a, SetmyInfo.DemoModuleA.Web)]
            else
                []
            end

        Supervisor.start_link(children,
            strategy: :one_for_one,
            name: SetmyInfo.DemoModuleA.Supervisor
        )
    end

    # Off inside another app's OTP release, where this app is a library
    # (config/runtime.exs), and in the test VM (config/test.exs). Default
    # true: under Mix every app serves.
    defp serve?, do: Application.get_env(:demo_module_a, :serve, true)
end
