defmodule SetmyInfo.Boot.Security.JwtTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Boot.Security.Jwt

    @secret "unit-test-secret-0123456789abcdefghij"
    @now 1_800_000_000

    defp claims(extra \\ %{}), do: Map.merge(%{"sub" => "alice", "exp" => @now + 60}, extra)

    defp verify(token, opts \\ []),
        do: Jwt.verify(token, @secret, Keyword.put_new(opts, :now, @now))

    defp part(map), do: map |> JSON.encode!() |> Base.url_encode64(padding: false)

    describe "sign/2 and verify/3" do
        test "a signed token verifies and gives the claims back" do
            claims = claims(%{"roles" => ["admin"], "tenantId" => "t1"})
            assert {:ok, ^claims} = claims |> Jwt.sign(@secret) |> verify()
        end

        test "the token is three base64url parts with an HS256 header" do
            [header, _payload, _signature] = claims() |> Jwt.sign(@secret) |> String.split(".")
            assert {:ok, json} = Base.url_decode64(header, padding: false)
            assert %{"alg" => "HS256", "typ" => "JWT"} = JSON.decode!(json)
        end

        test "another secret does not verify" do
            token = Jwt.sign(claims(), String.duplicate("x", 32))
            assert verify(token) == {:error, :invalid_signature}
        end

        test "a changed payload does not verify" do
            [header, _payload, signature] = claims() |> Jwt.sign(@secret) |> String.split(".")
            forged = Enum.join([header, part(claims(%{"roles" => ["admin"]})), signature], ".")
            assert verify(forged) == {:error, :invalid_signature}
        end

        test "a signature of another length does not verify" do
            [header, payload, _signature] = claims() |> Jwt.sign(@secret) |> String.split(".")

            assert verify("#{header}.#{payload}.#{Base.url_encode64("short", padding: false)}") ==
                     {:error, :invalid_signature}
        end
    end

    describe "verify/3 refuses" do
        test "the none algorithm and every other one" do
            for alg <- ["none", "HS512", "RS256"] do
                token = Enum.join([part(%{"alg" => alg}), part(claims()), ""], ".")
                assert verify(token) == {:error, :unsupported_algorithm}
            end
        end

        test "malformed tokens" do
            not_json = "#{part(%{"alg" => "HS256"})}.bm90LWpzb24."
            header_not_object = "#{part([1])}.#{part(%{})}."

            for token <- ["", "a.b", "a.b.c.d", "!!.!!.!!", not_json, header_not_object] do
                assert verify(token) == {:error, :malformed}
            end
        end

        test "an expired token, and one without exp" do
            assert claims(%{"exp" => @now}) |> Jwt.sign(@secret) |> verify() == {:error, :expired}
            assert %{"sub" => "a"} |> Jwt.sign(@secret) |> verify() == {:error, :missing_expiration}
            assert %{"exp" => "soon"} |> Jwt.sign(@secret) |> verify() == {:error, :missing_expiration}
        end

        test "a token that is not valid yet" do
            assert claims(%{"nbf" => @now + 10}) |> Jwt.sign(@secret) |> verify() ==
                     {:error, :not_yet_valid}

            assert {:ok, _claims} = claims(%{"nbf" => @now}) |> Jwt.sign(@secret) |> verify()
        end

        test "another issuer, when an issuer is required" do
            token = Jwt.sign(claims(%{"iss" => "https://iam.example"}), @secret)

            assert {:ok, _claims} = verify(token, issuer: "https://iam.example")
            assert {:ok, _claims} = verify(token, issuer: "")
            assert verify(token, issuer: "https://other.example") == {:error, :invalid_issuer}

            assert claims() |> Jwt.sign(@secret) |> verify(issuer: "https://iam.example") ==
                     {:error, :invalid_issuer}
        end

        test "another audience, when an audience is required" do
            single = Jwt.sign(claims(%{"aud" => "example"}), @secret)
            several = Jwt.sign(claims(%{"aud" => ["other", "example"]}), @secret)

            assert {:ok, _claims} = verify(single, audience: "example")
            assert {:ok, _claims} = verify(several, audience: "example")
            assert {:ok, _claims} = verify(single, audience: nil)
            assert verify(single, audience: "another") == {:error, :invalid_audience}
            assert verify(several, audience: "another") == {:error, :invalid_audience}

            assert claims() |> Jwt.sign(@secret) |> verify(audience: "example") ==
                     {:error, :invalid_audience}
        end
    end

    describe "check_secret!/1" do
        test "accepts 32 bytes and more, refuses shorter ones and non-binaries" do
            assert Jwt.check_secret!(String.duplicate("s", 32)) == :ok

            assert_raise ArgumentError, ~r/at least 32 bytes/, fn ->
                Jwt.check_secret!(String.duplicate("s", 31))
            end

            assert_raise ArgumentError, fn -> Jwt.check_secret!(nil) end
            assert_raise ArgumentError, fn -> Jwt.sign(claims(), "short") end
            assert_raise ArgumentError, fn -> Jwt.verify("a.b.c", "short") end
        end
    end

    describe "EdDSA" do
        setup do
            {private_key, public_key} = SetmyInfo.Cryptography.Signing.generate_key_pair()
            %{private_key: private_key, public_key: public_key}
        end

        test "signs with the private key and verifies with the public key", keys do
            claims = %{"sub" => "alice", "exp" => System.os_time(:second) + 60}
            token = Jwt.sign(claims, {:eddsa, keys.private_key})

            assert token
                   |> String.split(".")
                   |> hd()
                   |> Base.url_decode64!(padding: false)
                   |> JSON.decode!() ==
                       %{"alg" => "EdDSA", "typ" => "JWT"}

            assert Jwt.verify(token, {:eddsa, keys.public_key}) == {:ok, claims}
        end

        test "agrees with the cryptography library's tokens", keys do
            claims = %{"sub" => "alice", "exp" => System.os_time(:second) + 60}
            token = SetmyInfo.Cryptography.Signing.jwt(claims, keys.private_key)
            assert Jwt.verify(token, {:eddsa, keys.public_key}) == {:ok, claims}
        end

        test "refuses another key, an HS256 token and a damaged signature", keys do
            claims = %{"exp" => System.os_time(:second) + 60}
            {_other_private, other_public} = SetmyInfo.Cryptography.Signing.generate_key_pair()
            token = Jwt.sign(claims, {:eddsa, keys.private_key})
            [header, payload, _signature] = String.split(token, ".")

            assert Jwt.verify(token, {:eddsa, other_public}) == {:error, :invalid_signature}
            damaged = header <> "." <> payload <> ".AAAA"
            assert Jwt.verify(damaged, {:eddsa, keys.public_key}) == {:error, :invalid_signature}

            hs256 = Jwt.sign(claims, String.duplicate("s", 32))
            assert Jwt.verify(hs256, {:eddsa, keys.public_key}) == {:error, :unsupported_algorithm}
            assert Jwt.verify(token, String.duplicate("s", 32)) == {:error, :unsupported_algorithm}
        end

        test "a key that is not 32 bytes is refused" do
            assert_raise ArgumentError, ~r/32 bytes/, fn -> Jwt.verify("a.b.c", {:eddsa, "short"}) end
        end
    end
end
