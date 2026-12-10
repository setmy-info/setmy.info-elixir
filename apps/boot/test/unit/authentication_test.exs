defmodule SetmyInfo.Boot.Security.AuthenticationTest do
    @moduledoc """
    Unit tier: the configuration is built in memory and kept with
    `SetmyInfo.Boot.Configuration.put/2`, no file and no environment.
    """

    use ExUnit.Case, async: true

    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Authentication
    alias SetmyInfo.Boot.Security.Jwt
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @app :boot_authentication_test
    @secret "authentication-test-secret-0123456789"

    setup_all do
        jwt = %{
            "secret" => @secret,
            "issuer" => "",
            "audience" => "",
            "rolesClaim" => "roles",
            "tenantClaim" => "t"
        }

        config = %ApplicationConfig{
            merged_configuration: %{"smi" => %{"security" => %{"jwt" => jwt}}}
        }

        Configuration.put(@app, config)
        :ok
    end

    defp token(claims \\ %{}) do
        %{"sub" => "alice", "roles" => ["admin"], "t" => "t1", "exp" => System.os_time(:second) + 60}
        |> Map.merge(claims)
        |> Jwt.sign(@secret)
    end

    defp call(conn), do: Authentication.call(conn, Authentication.init(otp_app: @app))

    test "no Authorization header leaves the request anonymous" do
        conn = call(conn(:get, "/"))

        refute conn.halted
        assert conn.assigns.principal == nil
    end

    test "a valid bearer token assigns the principal, with the configured tenant claim" do
        conn = conn(:get, "/") |> put_req_header("authorization", "Bearer " <> token()) |> call()

        refute conn.halted

        assert %Principal{subject: "alice", roles: ["admin"], tenant_id: "t1"} =
                 conn.assigns.principal
    end

    test "the scheme is case-insensitive" do
        conn = conn(:get, "/") |> put_req_header("authorization", "bearer " <> token()) |> call()
        assert conn.assigns.principal.subject == "alice"
    end

    test "an invalid token, another scheme or a bare token are refused with 401" do
        expired = token(%{"exp" => System.os_time(:second) - 1})

        for authorization <- [
              "Bearer " <> expired,
              "Bearer x.y.z",
              "Basic YWxpY2U6cHc=",
              token(),
              "Bearer"
            ] do
            conn = conn(:get, "/") |> put_req_header("authorization", authorization) |> call()

            assert conn.halted
            assert conn.status == 401
            assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_token")]
            assert JSON.decode!(conn.resp_body) == %{"error" => "unauthorized"}
        end
    end

    test "settings/1 reads the configuration, with defaults for what is absent" do
        assert Authentication.settings(@app)[:tenant_claim] == "t"

        Configuration.put(:boot_authentication_defaults, %ApplicationConfig{merged_configuration: %{}})

        assert Authentication.settings(:boot_authentication_defaults) == [
                 algorithm: "HS256",
                 secret: "",
                 public_key: "",
                 issuer: "",
                 audience: "",
                 roles_claim: "roles",
                 tenant_claim: "tenantId"
               ]
    end

    test "validate!/1 accepts a long secret and names the override for a short one" do
        assert Authentication.validate!(@app) == :ok

        Configuration.put(:boot_authentication_empty, %ApplicationConfig{merged_configuration: %{}})

        assert_raise ArgumentError, ~r/SMI_SECURITY_JWT_SECRET/, fn ->
            Authentication.validate!(:boot_authentication_empty)
        end
    end

    defp put_jwt(app, jwt) do
        config = %{"smi" => %{"security" => %{"jwt" => jwt}}}
        Configuration.put(app, %ApplicationConfig{merged_configuration: config})
    end

    defp bearer(token, app),
        do:
            conn(:get, "/")
            |> put_req_header("authorization", "Bearer " <> token)
            |> Authentication.call(app)

    describe "EdDSA" do
        setup do
            {private_key, public_key} = SetmyInfo.Cryptography.Signing.generate_key_pair()
            app = :"boot_authentication_eddsa_#{System.unique_integer([:positive])}"
            pem = SetmyInfo.Cryptography.Signing.public_key_to_pem(public_key)
            jwt = %{"algorithm" => "EdDSA", "publicKey" => pem, "secret" => ""}
            put_jwt(app, jwt)
            %{app: app, private_key: private_key}
        end

        test "a token signed with the private key is accepted, an HS256 one is not", context do
            claims = %{
                "sub" => "bob",
                "roles" => ["user"],
                "tenantId" => "t9",
                "exp" => System.os_time(:second) + 60
            }

            eddsa = Jwt.sign(claims, {:eddsa, context.private_key})
            hs256 = Jwt.sign(claims, @secret)

            conn = bearer(eddsa, context.app)
            assert %Principal{subject: "bob", tenant_id: "t9"} = conn.assigns.principal

            conn = bearer(hs256, context.app)
            assert conn.status == 401
            assert Authentication.validate!(context.app) == :ok
        end

        test "key/1 and validate!/1 refuse an unreadable public key or another algorithm" do
            assert_raise ArgumentError, ~r/not an Ed25519 public key/, fn ->
                Authentication.key(algorithm: "EdDSA", public_key: "")
            end

            assert_raise ArgumentError, ~r/"RS256" is not HS256 or EdDSA/, fn ->
                Authentication.key(algorithm: "RS256")
            end

            jwt = %{"algorithm" => "EdDSA", "publicKey" => "nope"}
            put_jwt(:boot_authentication_bad_key, jwt)

            assert_raise ArgumentError, ~r/SMI_SECURITY_JWT_PUBLIC_KEY/, fn ->
                Authentication.validate!(:boot_authentication_bad_key)
            end
        end
    end
end
