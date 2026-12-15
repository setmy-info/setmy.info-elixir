defmodule SetmyInfo.Jwt do
    @moduledoc """
    JSON Web Tokens (RFC 7519) as data and functions - the Elixir row of
    java-jwt-models. Java keeps the data, the signing and the parsing in one
    object; here they are apart:

    | java-jwt-models                       | Here                                                     |
    |---------------------------------------|----------------------------------------------------------|
    | `JWTService` (`new`, `init()`)        | `SetmyInfo.Jwt.Service` (`new/1`, `init!/1`), a struct   |
    | `JWTToken` fields and setters         | `SetmyInfo.Jwt.Token`, a struct; `put/2`, `put_claim/3`  |
    | `ExtendedJWTToken extends JWTToken`   | `SetmyInfo.Jwt.ExtendedToken`, holding a `Token`         |
    | `setClaims()` / `populate()` override | the `SetmyInfo.Jwt.Model` protocol                       |
    | `token.toString()`                    | `encode/1`, also `to_string(token)`                      |
    | `token.parse(string)` (fills itself)  | `parse/3`: a new, filled model, or an error              |
    | `getClaimAsString(...)` ...           | `claim_as_string/2` ...                                  |
    | `ForbiddenException`, `ExpiredException` | `{:error, %ForbiddenError{}}`, `{:error, %ExpiredError{}}`; `parse!/3` raises them |

    An example, as java-jwt-models' tests build one:

        alias SetmyInfo.Jwt
        alias SetmyInfo.Jwt.ExtendedToken

        token_string =
            "JWT_FOR_FRONTENDS_SERVICE"
            |> ExtendedToken.new()
            |> Jwt.put_defaults()
            |> Jwt.put_uuid_jwt_id()
            |> Jwt.put(subject: "312121212120000", audience: ["Hello", "World", "audience"])
            |> ExtendedToken.put(user_id: "#12345", roles: ["ADMINISTRATOR", "USER"], first_name: "FirstName")
            |> Jwt.put_claim("intClaim", 123)
            |> to_string()

        {:ok, parsed} = Jwt.parse(ExtendedToken.new("JWT_FOR_FRONTENDS_SERVICE"), token_string)
        parsed.user_id                      #=> "#12345"
        Jwt.claim_as_integer(parsed, "intClaim")  #=> 123

    `parse/3` accepts a token only when all hold: three parts; a header and
    payload that are JSON objects; `alg` is the service's (never `none`, never
    another); the signature verifies; `iss` is the service's issuer; `exp` is
    present and not past, `nbf` and `iat` are not in the future - each with a
    leeway of one second, as java-jwt-models.
    """

    alias SetmyInfo.Commons.String.Operations, as: StringOperations
    alias SetmyInfo.Cryptography.Jws
    alias SetmyInfo.Jwt.ExpiredError
    alias SetmyInfo.Jwt.ForbiddenError
    alias SetmyInfo.Jwt.Model
    alias SetmyInfo.Jwt.Service
    alias SetmyInfo.Jwt.Token

    @leeway_seconds 1

    @doc "The token string of `model`, signed by its service (java-jwt-models: `toString()`)."
    @spec encode(Model.t()) :: String.t()
    def encode(model) do
        token = Model.token(model)
        service = Service.instance!(token.service_name)

        payload =
            token
            |> Token.claim_map()
            |> Map.merge(Token.json_values(Model.claims(model)))
            |> Map.merge(Token.rfc_claim_map(token, service.issuer))

        input = part(%{"alg" => service.algorithm_name, "typ" => "JWT"}) <> "." <> part(payload)
        signature = Jws.sign(service.algorithm_name, input, Service.signing_key!(service))
        input <> "." <> Base.url_encode64(signature, padding: false)
    end

    defp part(map), do: map |> JSON.encode!() |> Base.url_encode64(padding: false)

    @doc """
    Verifies `token_string` with the service of `model` and returns `model`
    filled from it: `{:ok, model}`, `{:error, %SetmyInfo.Jwt.ExpiredError{}}`
    or `{:error, %SetmyInfo.Jwt.ForbiddenError{}}`. `model` is the empty
    model to fill, `ExtendedToken.new("SERVICE")` say. Option: `:now`, a
    `DateTime` (default the system time).
    """
    @spec parse(Model.t(), String.t(), keyword()) ::
            {:ok, Model.t()} | {:error, ForbiddenError.t() | ExpiredError.t()}
    def parse(model, token_string, opts \\ []) when is_binary(token_string) do
        token = Model.token(model)
        service = Service.instance!(token.service_name)
        now = opts |> Keyword.get_lazy(:now, &DateTime.utc_now/0) |> DateTime.to_unix()

        with {:ok, header_part, payload_part, signature_part} <- split(token_string),
             {:ok, header} <- json_object(header_part),
             :ok <- check_algorithm(header, service.algorithm_name),
             {:ok, payload} <- json_object(payload_part),
             :ok <- check_signature(service, header_part <> "." <> payload_part, signature_part),
             :ok <- check_issuer(payload, service.issuer),
             :ok <- check_times(payload, now) do
            {:ok, Model.populate(model, Token.populate(token, payload), payload)}
        end
    end

    @doc "`parse/3` that returns the filled model, or raises the error."
    @spec parse!(Model.t(), String.t(), keyword()) :: Model.t()
    def parse!(model, token_string, opts \\ []) do
        case parse(model, token_string, opts) do
            {:ok, model} -> model
            {:error, error} -> raise error
        end
    end

    defp split(token_string) do
        case String.split(token_string, ".") do
            [header, payload, signature] -> {:ok, header, payload, signature}
            parts -> forbidden("The token was expected to have 3 parts, but got #{length(parts)}.")
        end
    end

    defp json_object(part) do
        with {:ok, json} <- StringOperations.base64_to_binary(part),
             {:ok, map} when is_map(map) <- JSON.decode(json) do
            {:ok, map}
        else
            _not_a_json_object ->
                forbidden("The string '#{shown(part)}' doesn't have a valid JSON format.")
        end
    end

    defp shown(part) do
        case StringOperations.base64_to_binary(part) do
            {:ok, text} -> if String.valid?(text), do: text, else: part
            :error -> part
        end
    end

    defp check_algorithm(%{"alg" => algorithm}, algorithm), do: :ok

    defp check_algorithm(_header, _algorithm),
        do: forbidden("The provided Algorithm doesn't match the one defined in the JWT's Header.")

    defp check_signature(service, input, signature_part) do
        algorithm = service.algorithm_name

        with {:ok, signature} <- Base.url_decode64(signature_part, padding: false),
             true <- Jws.verify(algorithm, input, signature, Service.verification_key!(service)) do
            :ok
        else
            _invalid ->
                forbidden(
                    "The Token's Signature resulted invalid when verified using the Algorithm: #{algorithm}"
                )
        end
    end

    defp check_issuer(_payload, issuer) when issuer in [nil, ""], do: :ok
    defp check_issuer(%{"iss" => issuer}, issuer), do: :ok

    defp check_issuer(_payload, _issuer),
        do: forbidden("The Claim 'iss' value doesn't match the required one.")

    defp check_times(payload, now) do
        with {:ok, exp} <- numeric_date(payload, "exp"),
             {:ok, nbf} <- numeric_date(payload, "nbf"),
             {:ok, iat} <- numeric_date(payload, "iat") do
            cond do
                exp == nil ->
                    forbidden("The Token has no expiration (exp).")

                exp + @leeway_seconds < now ->
                    {:error, %ExpiredError{message: "The Token has expired on #{iso(exp)}."}}

                nbf != nil and nbf - @leeway_seconds > now ->
                    forbidden("The Token can't be used before #{iso(nbf)}.")

                iat != nil and iat - @leeway_seconds > now ->
                    forbidden("The Token can't be used before #{iso(iat)}.")

                true ->
                    :ok
            end
        end
    end

    defp numeric_date(payload, claim) do
        case payload[claim] do
            nil -> {:ok, nil}
            seconds when is_number(seconds) -> {:ok, trunc(seconds)}
            _other -> forbidden("The Claim '#{claim}' is not a NumericDate.")
        end
    end

    defp iso(seconds), do: seconds |> DateTime.from_unix!() |> DateTime.to_iso8601()

    defp forbidden(message), do: {:error, %ForbiddenError{message: message}}

    @doc "`model` with the standard fields of `fields` set (`Token.put/2` on its standard part)."
    @spec put(Model.t(), keyword()) :: Model.t()
    def put(model, fields), do: update_token(model, &Token.put(&1, fields))

    @doc "`model` with `nbf`, `iat` now and `exp` after the service's minutes (`Token.put_defaults/2`)."
    @spec put_defaults(Model.t(), DateTime.t()) :: Model.t()
    def put_defaults(model, now \\ DateTime.utc_now()),
        do: update_token(model, &Token.put_defaults(&1, now))

    @doc "`model` with a random UUID `jti` (`Token.put_uuid_jwt_id/1`)."
    @spec put_uuid_jwt_id(Model.t()) :: Model.t()
    def put_uuid_jwt_id(model), do: update_token(model, &Token.put_uuid_jwt_id/1)

    @doc "`model` with the claim `key` (`Token.put_claim/3`)."
    @spec put_claim(Model.t(), String.t(), Token.claim()) :: Model.t()
    def put_claim(model, key, value), do: update_token(model, &Token.put_claim(&1, key, value))

    defp update_token(model, fun), do: Model.put_token(model, fun.(Model.token(model)))

    for type <- [:string, :string_list, :boolean, :integer, :float, :date] do
        name = :"claim_as_#{type}"

        @doc "`Token.#{name}/2` of the standard part of a parsed `model`."
        def unquote(name)(model, key), do: Token.unquote(name)(Model.token(model), key)
    end
end

# Here and not beside the Model protocol: it calls SetmyInfo.Jwt.encode/1, and model.ex is used
# by this file, so placing it there made the two files a dependency cycle (mix xref.cycles).
defimpl String.Chars, for: SetmyInfo.Jwt.Token do
    def to_string(token), do: SetmyInfo.Jwt.encode(token)
end
