defmodule SetmyInfo.Jwt.ServiceTest do
    @moduledoc "java-jwt-models' JWTServiceTest."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Cryptography.Signing
    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.Service
    alias SetmyInfo.Jwt.ServiceError

    test "the registered services keep their algorithm" do
        assert Service.instance(@service_name).algorithm_name == "HS256"
        assert Service.instance(@rsa_service_name).algorithm_name == "RS256"
        assert Service.instance("NO_SUCH_SERVICE") == nil

        assert_raise ServiceError, ~r/No service by name "NO_SUCH_SERVICE"/, fn ->
            Service.instance!("NO_SUCH_SERVICE")
        end
    end

    test "find_algorithm! raises when the algorithm name is not set" do
        service = Data.hs_service(@service_name, nil)
        assert service.algorithm_name == nil

        assert_raise ServiceError, "Algorithm name should be set", fn ->
            Service.find_algorithm!(service)
        end
    end

    test "find_algorithm! raises when the algorithm name is empty or unknown" do
        assert_raise ServiceError, ~s(Algorithm "" is not supported!), fn ->
            Service.find_algorithm!(Data.hs_service(@service_name, ""))
        end

        assert_raise ServiceError, ~s(Algorithm "none" is not supported!), fn ->
            Service.find_algorithm!(Data.hs_service(@service_name, "none"))
        end
    end

    test "init! raises when an instance of that name is already registered" do
        assert_raise ServiceError,
                     ~s(Instance of service by name "JWT_FOR_FRONTENDS_SERVICE" exists!),
                     fn ->
                         Service.init!(Data.hs_service(@service_name, "HS256"))
                     end
    end

    test "init! refuses a secret shorter than the hash, and a key of the wrong kind" do
        short = %{Data.hs_service("SHORT", "HS256") | key: "7jxFWY8BhuQtLCjYJjPv4bX8"}

        message =
            ~s(Illegal arguments for "HS256" algorithm key: HS256 needs a secret of at least 32 bytes)

        assert_raise ServiceError, message, fn -> Service.init!(short) end

        {private, _public} = Data.rsa_keys()

        assert_raise ServiceError, ~r/ES256 needs an EC private key/, fn ->
            Service.init!(
                Service.new(service_name: "WRONG", algorithm_name: "ES256", private_key: private)
            )
        end

        assert_raise ServiceError, ~s(Algorithm "RS256" needs a key), fn ->
            Service.init!(Service.new(service_name: "NO_KEY", algorithm_name: "RS256"))
        end

        assert_raise ServiceError, ~r/Can't decode the given key/, fn ->
            Service.init!(
                Service.new(service_name: "BAD_KEY", algorithm_name: "RS256", public_key: "not a key")
            )
        end

        refute Service.instance("SHORT")
        assert_raise KeyError, fn -> Service.new(unknown: 1) end
    end

    for algorithm <- ["HS384", "HS512", "ES256", "ES384", "ES512", "EdDSA"] do
        test "a service of #{algorithm} signs and parses back" do
            algorithm = unquote(algorithm)
            name = @service_name <> algorithm

            service =
                case algorithm do
                    "HS" <> _size ->
                        Data.hs_service(name, algorithm)

                    "EdDSA" ->
                        {private, public} = Signing.generate_key_pair()

                        %{
                            Data.hs_service(name, algorithm)
                            | key: nil,
                                private_key: private,
                                public_key: public
                        }

                    "ES" <> size ->
                        curve = %{"256" => :secp256r1, "384" => :secp384r1, "512" => :secp521r1}[size]
                        private = :public_key.generate_key({:namedCurve, curve})
                        public = {{:ECPoint, elem(private, 4)}, elem(private, 3)}

                        %{
                            Data.hs_service(name, algorithm)
                            | key: nil,
                                private_key: private,
                                public_key: public
                        }
                end

            Service.init!(service)

            token_string =
                name |> ExtendedToken.new() |> Data.make_fully_populated_token() |> to_string()

            [header | _rest] = String.split(token_string, ".")

            header = header |> Base.url_decode64!(padding: false) |> JSON.decode!()
            assert header == %{"alg" => algorithm, "typ" => "JWT"}

            new_token = Jwt.parse!(ExtendedToken.new(name), token_string)
            assert new_token.token.subject == "312121212120000"
            assert new_token.roles == ["ADMINISTRATOR", "USER"]
            assert Jwt.claim_as_float(new_token, "doubleClaim") == 1.2
            assert new_token.last_name == "LastName"
        end
    end

    test "a service with the public key only verifies, and cannot sign" do
        {private, public} = Data.rsa_keys()

        signer =
            Service.init!(
                Service.new(
                    service_name: "SIGNER",
                    issuer: @issuer,
                    algorithm_name: "RS256",
                    private_key: private,
                    expiration_minutes: 5
                )
            )

        Service.init!(%{signer | service_name: "VERIFIER", private_key: nil, public_key: public})

        token_string = "SIGNER" |> ExtendedToken.new() |> Jwt.put_defaults() |> to_string()
        assert {:ok, _token} = Jwt.parse(ExtendedToken.new("VERIFIER"), token_string)

        assert_raise ServiceError, ~r/no private key/, fn ->
            "VERIFIER" |> ExtendedToken.new() |> Jwt.put_defaults() |> to_string()
        end

        assert_raise ServiceError, ~r/no public key/, fn ->
            Jwt.parse(ExtendedToken.new("SIGNER"), token_string)
        end
    end

    test "a token of another issuer is refused" do
        Service.init!(%{Data.hs_service("OTHER_ISSUER", "HS256") | issuer: "Somebody Else"})
        token_string = "OTHER_ISSUER" |> ExtendedToken.new() |> Jwt.put_defaults() |> to_string()

        message = "The Claim 'iss' value doesn't match the required one."

        assert {:error, %SetmyInfo.Jwt.ForbiddenError{message: ^message}} =
                 Jwt.parse(ExtendedToken.new(@service_name), token_string)
    end
end
