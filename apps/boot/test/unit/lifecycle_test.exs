defmodule SetmyInfo.Boot.LifecycleTest do
    use ExUnit.Case, async: false

    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Lifecycle
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @app :boot_lifecycle_test
    @defaults :boot_lifecycle_defaults_test

    defmodule Recorder do
        @moduledoc false
        @behaviour SetmyInfo.Boot.Lifecycle.Participant

        def name, do: "recorder"
        def prepare_shutdown, do: tell(:prepare_shutdown)
        def cancel_shutdown, do: tell(:cancel_shutdown)
        def drain(timeout), do: tell({:drain, timeout})
        def status, do: %{busy: 1}

        defp tell(message) do
            send(:persistent_term.get({__MODULE__, :test}), message)
            :ok
        end
    end

    defmodule Broken do
        @moduledoc false
        @behaviour SetmyInfo.Boot.Lifecycle.Participant

        def name, do: "broken"
        def prepare_shutdown, do: raise("prepare failed")
        def cancel_shutdown, do: exit(:gone)
        def drain(_timeout), do: {:timeout, %{left: 1}}
        def status, do: raise("no status")
    end

    setup do
        Configuration.put(@app, %ApplicationConfig{
            merged_configuration: %{"smi" => %{"lifecycle" => %{"shutdownTimeout" => 1000}}},
            profiles_list: []
        })

        :persistent_term.put({Recorder, :test}, self())
        on_exit(fn -> :persistent_term.erase({Lifecycle, :phase}) end)
        :ok
    end

    defp start do
        start_supervised!({Lifecycle, otp_app: @app, participants: [Recorder, Broken]})
    end

    # Ends a test that started the process: ExUnit itself would stop it only after
    # the log capture of the test has ended, and the drain would be printed.
    defp stop, do: stop_supervised!(Lifecycle)

    defp call(method, path, body \\ nil, roles \\ ["admin"]) do
        conn =
            method
            |> conn(path)
            |> assign(:principal, %Principal{subject: "op", roles: roles})
            |> Map.put(:body_params, body || %{})

        conn = Lifecycle.Plug.call(conn, Lifecycle.Plug.init(otp_app: @app))
        {conn.status, JSON.decode!(conn.resp_body)}
    end

    test "the child spec waits longer than the drain" do
        spec = Lifecycle.child_spec(otp_app: @app)
        assert spec.shutdown == 6000

        Configuration.put(@defaults, %ApplicationConfig{
            merged_configuration: %{"smi" => %{"lifecycle" => %{"shutdownTimeout" => "soon"}}},
            profiles_list: []
        })

        assert Lifecycle.shutdown_timeout(@defaults) == 30_000
    end

    test "running accepts, preparing refuses, cancelling accepts again" do
        start()
        assert Lifecycle.phase() == :running
        assert Lifecycle.accepting?()
        assert Lifecycle.health() == :ok

        assert Lifecycle.prepare_shutdown("release") == :ok
        assert_received :prepare_shutdown
        refute Lifecycle.accepting?()
        assert Lifecycle.health() == :error
        assert %{phase: :preparing_shutdown, reason: "release"} = Lifecycle.status()

        assert Lifecycle.cancel_shutdown() == :ok
        assert_received :cancel_shutdown
        assert Lifecycle.phase() == :running
        stop()
    end

    test "a failing participant does not stop the others" do
        start()
        assert %{participants: %{"recorder" => %{busy: 1}, "broken" => %{}}} = Lifecycle.status()
        assert Lifecycle.prepare_shutdown() == :ok
        assert Lifecycle.cancel_shutdown() == :ok
        stop()
    end

    test "a stop drains every participant, then nothing is accepted" do
        start()
        stop()

        assert_received :prepare_shutdown
        assert_received {:drain, timeout} when timeout <= 1000
        assert Lifecycle.phase() == :stopping
    end

    test "the REST endpoints" do
        start()

        assert {200, %{"phase" => "running", "accepting" => true}} = call(:get, "/")

        assert {200, %{"phase" => "preparing_shutdown", "reason" => "maintenance"}} =
                 call(:post, "/prepare-shutdown", %{"reason" => "maintenance"})

        assert {200, %{"phase" => "running"}} = call(:post, "/cancel-shutdown")
        assert {404, _body} = call(:post, "/shutdown")
        assert {404, _body} = call(:get, "/nothing")
        assert {403, _body} = call(:get, "/", nil, ["user"])
        assert Lifecycle.Plug.roles(@app) == ["admin"]
        stop()
    end
end
