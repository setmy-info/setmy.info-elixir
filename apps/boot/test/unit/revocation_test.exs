defmodule SetmyInfo.Boot.Security.RevocationTest do
    @moduledoc "Unit tier: the plug with no revoked file configured, and requests it does not look at."
    use ExUnit.Case, async: true

    import Plug.Test

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Security.Revocation
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @app :boot_revocation_unit_test

    setup_all do
        Configuration.put(@app, %ApplicationConfig{
            merged_configuration: %{"smi" => %{"security" => %{"jwt" => %{}}}}
        })

        :ok
    end

    defp call(principal),
        do: conn(:get, "/") |> Plug.Conn.assign(:principal, principal) |> Revocation.call(@app)

    test "nothing is revoked without a revokedFile" do
        conn = call(%Principal{claims: %{"jti" => "a"}})
        refute conn.halted
        assert conn.status == nil
    end

    test "no principal, or a token without jti, passes untouched" do
        refute call(nil).halted
        refute call(%Principal{claims: %{}}).halted
    end

    test "revoked/1 of nothing configured is empty" do
        assert Revocation.revoked(nil) == []
        assert Revocation.revoked("") == []
    end
end
