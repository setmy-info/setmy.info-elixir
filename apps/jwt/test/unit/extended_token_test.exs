defmodule SetmyInfo.Jwt.ExtendedTokenTest do
    @moduledoc "java-jwt-models' ExtendedTokenTest: a token reads its settings from its service."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.Model
    alias SetmyInfo.Jwt.Token

    setup do
        %{token: ExtendedToken.new(@service_name)}
    end

    test "given token should have key from service", %{token: token} do
        assert Token.key(token.token) == @example_secret_key
    end

    test "given token should have issuer from service", %{token: token} do
        assert Token.issuer(token.token) == @issuer
    end

    test "session minutes from service", %{token: token} do
        assert Token.expiration_minutes(token.token) == @example_session_minutes
    end

    test "the extended claims, nil ones left out when encoded", %{token: token} do
        token = ExtendedToken.put(token, user_id: "#1", roles: ["USER"])

        assert Model.claims(token) == %{
                 "uid" => "#1",
                 "rls" => ["USER"],
                 "fnm" => nil,
                 "mnm" => nil,
                 "lnm" => nil
               }

        assert ExtendedToken.claim_names().user_id == "uid"
        assert_raise KeyError, fn -> ExtendedToken.put(token, token: nil) end
        assert_raise KeyError, fn -> ExtendedToken.put(token, subject: "x") end
    end
end
