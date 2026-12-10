defmodule SetmyInfo.Boot.ActuatorTest do
    use ExUnit.Case, async: true

    import Plug.Test

    alias SetmyInfo.Boot.Actuator
    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @app :boot_actuator_test

    def up, do: :ok
    def down, do: {:error, :refused}

    setup_all do
        config = %ApplicationConfig{
            merged_configuration: %{"application" => %{"name" => "actuator-test"}},
            profiles_list: ["local"]
        }

        Configuration.put(@app, config)
        :ok
    end

    defp call(path, checks \\ [db: {__MODULE__, :up, []}], method \\ :get) do
        conn = method |> conn(path) |> Actuator.call(Actuator.init(otp_app: @app, checks: checks))
        {conn.status, JSON.decode!(conn.resp_body)}
    end

    test "health and readiness are UP with every check UP" do
        for path <- ["/health", "/health/readiness"] do
            assert call(path) ==
                     {200, %{"status" => "UP", "components" => %{"db" => %{"status" => "UP"}}}}
        end

        assert call("/health", []) == {200, %{"status" => "UP", "components" => %{}}}
    end

    test "one check DOWN makes health and readiness 503 DOWN, liveness stays UP" do
        checks = [db: {__MODULE__, :down, []}, cache: {__MODULE__, :up, []}]

        assert {503, %{"status" => "DOWN", "components" => components}} =
                 call("/health/readiness", checks)

        assert components == %{"db" => %{"status" => "DOWN"}, "cache" => %{"status" => "UP"}}
        assert call("/health/liveness", checks) == {200, %{"status" => "UP"}}
    end

    test "info names the application, its version, profiles and runtime" do
        assert {200, info} = call("/info")
        assert info["app"]["name"] == "actuator-test"
        assert info["profiles"] == ["local"]
        assert info["runtime"] == %{"elixir" => System.version(), "otp" => System.otp_release()}
        assert info["git"] == %{}
    end

    test "info shows the git info given, git_info/0 reads this checkout" do
        git = %{branch: "master", commit: %{id: "d9f98bc", time: "2026-12-10T08:00:00+02:00"}}
        conn = :get |> conn("/info") |> Actuator.call(Actuator.init(otp_app: @app, git: git))

        assert JSON.decode!(conn.resp_body)["git"] ==
                 %{
                     "branch" => "master",
                     "commit" => %{"id" => "d9f98bc", "time" => "2026-12-10T08:00:00+02:00"}
                 }

        assert %{branch: branch, commit: %{id: id, time: time}} = Actuator.git_info()
        assert is_binary(branch) and branch != ""
        assert id =~ ~r/^[0-9a-f]{7,}$/
        assert {:ok, _datetime, _offset} = DateTime.from_iso8601(time)
    end

    test "other paths and methods are 404" do
        assert call("/env") == {404, %{"error" => "not_found"}}
        assert call("/health", [], :post) == {404, %{"error" => "not_found"}}
    end
end
