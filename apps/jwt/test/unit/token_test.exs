defmodule SetmyInfo.Jwt.TokenTest do
    @moduledoc "java-jwt-models' JWTTokenTest, and the data functions of a token."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt.NotParsedError
    alias SetmyInfo.Jwt.Token

    setup do
        %{jwt_token: Token.new(@service_name)}
    end

    test "new/1 sets the service name", %{jwt_token: jwt_token} do
        assert jwt_token.service_name == "JWT_FOR_FRONTENDS_SERVICE"
    end

    test "validate_for_parsing!/1 raises for a token that was not parsed", %{jwt_token: jwt_token} do
        assert_raise NotParsedError, "Token is not parsed!", fn ->
            Token.validate_for_parsing!(jwt_token)
        end

        assert_raise NotParsedError, fn -> Token.claim_as_string(jwt_token, "sub") end
    end

    test "put_defaults/2: nbf and iat now, exp the service's 15 minutes later", %{
        jwt_token: jwt_token
    } do
        token = Token.put_defaults(jwt_token, ~U[2026-12-12 10:00:00.123456Z])

        assert token.not_before == ~U[2026-12-12 10:00:00Z]
        assert token.issued_at == ~U[2026-12-12 10:00:00Z]
        assert token.expires_at == ~U[2026-12-12 10:15:00Z]
    end

    test "put_uuid_jwt_id/1 sets a new version 4 UUID every time", %{jwt_token: jwt_token} do
        first = Token.put_uuid_jwt_id(jwt_token).jwt_id
        second = Token.put_uuid_jwt_id(jwt_token).jwt_id

        assert first =~ ~r/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/
        assert first != second
    end

    test "put/2 sets standard fields only", %{jwt_token: jwt_token} do
        assert Token.put(jwt_token, subject: "s", audience: ["a"]).audience == ["a"]
        assert_raise KeyError, fn -> Token.put(jwt_token, user_id: "x") end
    end

    test "put_claim/3 takes the claim kinds of java-jwt-models and refuses the rest", %{
        jwt_token: jwt_token
    } do
        token =
            jwt_token
            |> Token.put_claim("b", true)
            |> Token.put_claim("i", 1)
            |> Token.put_claim("f", 1.5)
            |> Token.put_claim("s", "x")
            |> Token.put_claim("d", @moment)
            |> Token.put_claim("l", ["x", "y"])

        assert Token.claim_map(token) == %{
                 "b" => true,
                 "i" => 1,
                 "f" => 1.5,
                 "s" => "x",
                 "d" => 4_133_664_900,
                 "l" => ["x", "y"]
               }

        assert_raise ArgumentError, ~r/standard claim/, fn -> Token.put_claim(jwt_token, "exp", 1) end
        assert_raise ArgumentError, fn -> Token.put_claim(jwt_token, "m", %{}) end
        assert_raise ArgumentError, fn -> Token.put_claim(jwt_token, "l", [1]) end
    end

    test "the moment of java-jwt-models' Data is 4133664900", _context do
        assert DateTime.to_unix(@moment) == 4_133_664_900
        assert DateTime.to_unix(@moment_minus_15) == 4_133_664_000
        assert DateTime.to_unix(@moment_minus_30) == 4_133_663_100
    end
end
