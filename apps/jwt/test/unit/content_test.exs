defmodule SetmyInfo.Jwt.ContentTest do
    @moduledoc "java-jwt-models' ContentTest: the exact token content, and parsing it back."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.Token

    # {"alg":"HS256","typ":"JWT"} - the same first part as java-jwt-models'
    @hs256_header "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"

    defp fixed_token(service_name) do
        service_name
        |> ExtendedToken.new()
        |> Data.make_fully_populated_token()
        |> Jwt.put(jwt_id: @uuid_string, not_before: @moment_minus_30, issued_at: @moment_minus_30)
        |> Jwt.put(expires_at: @moment_minus_15)
    end

    defp decode(part), do: part |> Base.url_decode64!(padding: false) |> JSON.decode!()

    test "token content: the header, every claim, and the HMAC-SHA256 signature" do
        token_string = to_string(fixed_token(@service_name))
        [header, payload, signature] = String.split(token_string, ".")

        assert header == @hs256_header

        # The payload of java-jwt-models' tokenContent test.
        assert decode(payload) == %{
                 "stringClaim" => "something",
                 "sub" => "312121212120000",
                 "fnm" => "FirstName",
                 "iss" => "Hear And See Systems LLC",
                 "lnm" => "LastName",
                 "mnm" => "MiddleName",
                 "doubleClaim" => 1.2,
                 "intClaim" => 123,
                 "uid" => "#12345",
                 "aud" => ["Hello", "World", "audience"],
                 "dateClaim" => 4_133_664_900,
                 "nbf" => 4_133_663_100,
                 "longClaim" => 321,
                 "booleanClaim" => true,
                 "rls" => ["ADMINISTRATOR", "USER"],
                 "exp" => 4_133_664_000,
                 "iat" => 4_133_663_100,
                 "jti" => "afad8212-27da-46cd-a90b-ce7c2502b953"
               }

        expected = :crypto.mac(:hmac, :sha256, @example_secret_key, header <> "." <> payload)
        assert Base.url_decode64!(signature, padding: false) == expected

        assert to_string(fixed_token(@service_name)) == token_string,
               "the same data gives the same token"
    end

    test "rsa token content: RS256 header, the same claims" do
        [header, payload, _signature] =
            @rsa_service_name |> fixed_token() |> Jwt.encode() |> String.split(".")

        assert decode(header) == %{"alg" => "RS256", "typ" => "JWT"}
        assert decode(payload)["uid"] == "#12345"
    end

    for service <- [@service_name, @rsa_service_name] do
        test "token parsing, #{service}" do
            token_string =
                unquote(service)
                |> ExtendedToken.new()
                |> Data.make_fully_populated_token()
                |> to_string()

            assert {:ok, new_token} = Jwt.parse(ExtendedToken.new(unquote(service)), token_string)

            assert new_token.token.subject == "312121212120000"
            assert new_token.token.audience == ["Hello", "World", "audience"]
            assert new_token.user_id == "#12345"
            assert new_token.roles == ["ADMINISTRATOR", "USER"]
            assert Jwt.claim_as_date(new_token, "dateClaim") == @moment
            assert Jwt.claim_as_integer(new_token, "intClaim") == 123
            assert Jwt.claim_as_integer(new_token, "longClaim") == 321
            assert Jwt.claim_as_boolean(new_token, "booleanClaim")
            assert Jwt.claim_as_string(new_token, "stringClaim") == "something"
            assert Jwt.claim_as_float(new_token, "doubleClaim") == 1.2
            assert Jwt.claim_as_string_list(new_token, "rls") == ["ADMINISTRATOR", "USER"]
            assert new_token.first_name == "FirstName"
            assert new_token.middle_name == "MiddleName"
            assert new_token.last_name == "LastName"
        end
    end

    test "a claim of another type reads as nil" do
        token_string =
            @service_name |> ExtendedToken.new() |> Data.make_fully_populated_token() |> to_string()

        new_token = Jwt.parse!(ExtendedToken.new(@service_name), token_string)

        assert Jwt.claim_as_integer(new_token, "stringClaim") == nil
        assert Jwt.claim_as_string(new_token, "missing") == nil
        assert Jwt.claim_as_float(new_token, "intClaim") == 123.0
    end

    test "a plain Token parses too, its other claims in claims" do
        token_string =
            @service_name |> ExtendedToken.new() |> Data.make_fully_populated_token() |> to_string()

        {:ok, token} = Jwt.parse(Token.new(@service_name), token_string)

        assert token.subject == "312121212120000"
        assert token.claims["uid"] == "#12345"
        refute Map.has_key?(token.claims, "exp")
    end
end
