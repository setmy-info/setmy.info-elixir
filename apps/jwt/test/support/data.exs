defmodule SetmyInfo.Jwt.Data do
    @moduledoc """
    The shared test data of java-jwt-models' `Data`: services, names, moments.
    `use SetmyInfo.Jwt.Data` gives a test module the constants as attributes,
    as `extends Data` did. `register_services!/0` runs once, from
    test_helper.exs (java-jwt-models: `doBeforeAllOnlyOnce()`).

    The secret differs from java-jwt-models' 24 byte example: RFC 7518 wants
    at least the hash size, and HS512 needs 64 bytes.
    """

    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.Service

    @service_name "JWT_FOR_FRONTENDS_SERVICE"
    @rsa_service_name "RSA_JWT_FOR_FRONTENDS_SERVICE"
    @issuer "Hear And See Systems LLC"
    @example_secret_key "7jxFWY8BhuQtLCjYJjPv4bX8-a-longer-example-secret-for-hs256-hs384-hs512-0123"
    @example_session_minutes 15

    defmacro __using__(_opts) do
        quote do
            alias SetmyInfo.Jwt.Data

            @service_name unquote(@service_name)
            @rsa_service_name unquote(@rsa_service_name)
            @issuer unquote(@issuer)
            @example_secret_key unquote(@example_secret_key)
            @example_session_minutes unquote(@example_session_minutes)
            @algorithm_name "HS256"
            @rsa_algorithm_name "RS256"
            @uuid_string "afad8212-27da-46cd-a90b-ce7c2502b953"
            # 28.12.2100 10:15:00 Europe/Tallinn
            @moment ~U[2100-12-28 08:15:00Z]
            @moment_minus_15 ~U[2100-12-28 08:00:00Z]
            @moment_minus_30 ~U[2100-12-28 07:45:00Z]
        end
    end

    @doc "Now, in seconds, and moved by `minutes` (nowMinus20 .. nowPlus20)."
    def now(minutes \\ 0),
        do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.add(minutes * 60)

    @doc "A new RSA key pair, `{private, public}`."
    def rsa_keys do
        private = :public_key.generate_key({:rsa, 2048, 65_537})
        {private, {:RSAPublicKey, elem(private, 2), elem(private, 3)}}
    end

    @doc "The HS256 and the RS256 service of every test."
    def register_services! do
        Service.init!(hs_service(@service_name, "HS256"))
        {private, public} = rsa_keys()

        Service.init!(
            Service.new(
                service_name: @rsa_service_name,
                issuer: @issuer,
                private_key: private,
                public_key: public,
                algorithm_name: "RS256",
                expiration_minutes: @example_session_minutes
            )
        )
    end

    @doc "An HMAC service named `name`, not registered."
    def hs_service(name, algorithm) do
        Service.new(
            service_name: name,
            issuer: @issuer,
            key: @example_secret_key,
            algorithm_name: algorithm,
            expiration_minutes: @example_session_minutes
        )
    end

    @doc "java-jwt-models' makeFullyPopulatedToken: every kind of claim."
    def make_fully_populated_token(token) do
        moment = ~U[2100-12-28 08:15:00Z]

        token
        |> SetmyInfo.Jwt.put_defaults()
        |> SetmyInfo.Jwt.put_uuid_jwt_id()
        |> SetmyInfo.Jwt.put(subject: "312121212120000", audience: ["Hello", "World", "audience"])
        |> ExtendedToken.put(
            user_id: "#12345",
            roles: ["ADMINISTRATOR", "USER"],
            first_name: "FirstName",
            middle_name: "MiddleName",
            last_name: "LastName"
        )
        |> SetmyInfo.Jwt.put_claim("dateClaim", moment)
        |> SetmyInfo.Jwt.put_claim("intClaim", 123)
        |> SetmyInfo.Jwt.put_claim("longClaim", 321)
        |> SetmyInfo.Jwt.put_claim("booleanClaim", true)
        |> SetmyInfo.Jwt.put_claim("stringClaim", "something")
        |> SetmyInfo.Jwt.put_claim("doubleClaim", 1.2)
    end
end
