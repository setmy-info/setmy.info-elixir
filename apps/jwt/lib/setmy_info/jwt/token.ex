defmodule SetmyInfo.Jwt.Token do
    @moduledoc """
    The standard claims of a JWT (RFC 7519 section 4.1), as data
    (java-jwt-models: `JWTToken`):

    | Field         | Claim | Meaning                                    |
    |---------------|-------|--------------------------------------------|
    | `subject`     | `sub` | Subject                                    |
    | `audience`    | `aud` | Audience, a list                           |
    | `jwt_id`      | `jti` | JWT ID                                     |
    | `not_before`  | `nbf` | Not Before, a `DateTime`                   |
    | `expires_at`  | `exp` | Expiration, a `DateTime`                   |
    | `issued_at`   | `iat` | Issued At, a `DateTime`                    |
    |               | `iss` | Issuer: always the service's               |

    plus any other claims (`put_claim/3`), and the service that signs and
    verifies it (`service_name`). Building is plain data, functions in, a new
    struct out; making the token string and parsing one are `SetmyInfo.Jwt`'s.
    `to_string/1` is `SetmyInfo.Jwt.encode/1`, as `toString()` was.

        "JWT_FOR_FRONTENDS_SERVICE"
        |> Token.new()
        |> Token.put_defaults()
        |> Token.put_uuid_jwt_id()
        |> Token.put(subject: "312121212120000", audience: ["Hello", "World"])
        |> Token.put_claim("intClaim", 123)
        |> to_string()

    A parsed token (`SetmyInfo.Jwt.parse/3`) also holds all its claims as
    they came (`parsed`), read with the `claim_as_*` functions.
    """

    alias SetmyInfo.Jwt.NotParsedError
    alias SetmyInfo.Jwt.Service

    @rfc_claims ~w(iss sub aud jti nbf exp iat)

    defstruct service_name: nil,
              subject: nil,
              audience: nil,
              jwt_id: nil,
              not_before: nil,
              expires_at: nil,
              issued_at: nil,
              claims: %{},
              parsed: nil

    @type claim :: boolean() | integer() | float() | String.t() | DateTime.t() | [String.t()]

    @type t :: %__MODULE__{
            service_name: String.t(),
            subject: String.t() | nil,
            audience: [String.t()] | nil,
            jwt_id: String.t() | nil,
            not_before: DateTime.t() | nil,
            expires_at: DateTime.t() | nil,
            issued_at: DateTime.t() | nil,
            claims: %{String.t() => claim()},
            parsed: map() | nil
          }

    @doc "A new, empty token of the service `service_name`."
    @spec new(String.t()) :: t()
    def new(service_name) when is_binary(service_name), do: %__MODULE__{service_name: service_name}

    @doc "The names of the standard claims, which `put_claim/3` does not take."
    @spec rfc_claims() :: [String.t()]
    def rfc_claims, do: @rfc_claims

    @doc "`token` with the standard fields of `fields` set; an unknown field raises `KeyError`."
    @spec put(t(), keyword()) :: t()
    def put(%__MODULE__{} = token, fields), do: struct!(token, fields)

    @doc """
    `nbf` and `iat` now, `exp` the service's `expiration_minutes` later
    (java-jwt-models: `setDefaults()`). Seconds: JWT times have no fractions.
    """
    @spec put_defaults(t(), DateTime.t()) :: t()
    def put_defaults(%__MODULE__{} = token, now \\ DateTime.utc_now()) do
        now = DateTime.truncate(now, :second)

        %{
            token
            | not_before: now,
                issued_at: now,
                expires_at: date_add_minutes(now, expiration_minutes(token))
        }
    end

    @doc "`jti` a new random UUID (java-jwt-models: `setUUIDJwtId()`)."
    @spec put_uuid_jwt_id(t()) :: t()
    def put_uuid_jwt_id(%__MODULE__{} = token), do: %{token | jwt_id: new_uuid_string()}

    @doc """
    `token` with the claim `key`: a boolean, an integer, a float, a text, a
    `DateTime` (written as seconds, a NumericDate) or a list of texts.
    The standard claims are set with `put/2`, so their names are refused here.
    """
    @spec put_claim(t(), String.t(), claim()) :: t()
    def put_claim(%__MODULE__{} = token, key, value) when is_binary(key) do
        cond do
            key in @rfc_claims -> raise ArgumentError, "#{key} is a standard claim: set it with put/2"
            claim?(value) -> %{token | claims: Map.put(token.claims, key, value)}
            true -> raise ArgumentError, "a claim is a boolean, number, text, DateTime or list of texts"
        end
    end

    defp claim?(value) when is_boolean(value) or is_number(value) or is_binary(value), do: true
    defp claim?(%DateTime{}), do: true
    defp claim?(values) when is_list(values), do: Enum.all?(values, &is_binary/1)
    defp claim?(_value), do: false

    @doc "The registered service of `token`."
    @spec service(t()) :: Service.t()
    def service(%__MODULE__{service_name: name}), do: Service.instance!(name)

    @doc "The issuer, the service's."
    @spec issuer(t()) :: String.t() | nil
    def issuer(token), do: service(token).issuer

    @doc "The HMAC secret, the service's."
    @spec key(t()) :: binary() | nil
    def key(token), do: service(token).key

    @doc "The default lifetime in minutes, the service's."
    @spec expiration_minutes(t()) :: non_neg_integer()
    def expiration_minutes(token), do: service(token).expiration_minutes

    @doc "A new random (version 4) UUID, as text."
    @spec new_uuid_string() :: String.t()
    def new_uuid_string do
        <<a::48, _version::4, b::12, _variant::2, c::62>> = :crypto.strong_rand_bytes(16)
        <<uuid::128>> = <<a::48, 4::4, b::12, 2::2, c::62>>

        uuid
        |> Integer.to_string(16)
        |> String.pad_leading(32, "0")
        |> String.downcase()
        |> then(fn hex ->
            Enum.join(
                [
                    binary_part(hex, 0, 8),
                    binary_part(hex, 8, 4),
                    binary_part(hex, 12, 4),
                    binary_part(hex, 16, 4),
                    binary_part(hex, 20, 12)
                ],
                "-"
            )
        end)
    end

    @doc "`date` plus `minutes`."
    @spec date_add_minutes(DateTime.t(), integer()) :: DateTime.t()
    def date_add_minutes(%DateTime{} = date, minutes), do: DateTime.add(date, minutes * 60, :second)

    @doc """
    The standard claims of `token` with the service's `issuer`, as JSON
    values; absent ones left out.
    """
    @spec rfc_claim_map(t(), String.t() | nil) :: map()
    def rfc_claim_map(%__MODULE__{} = token, issuer) do
        %{
            "iss" => issuer,
            "sub" => token.subject,
            "aud" => token.audience,
            "jti" => token.jwt_id,
            "nbf" => token.not_before,
            "exp" => token.expires_at,
            "iat" => token.issued_at
        }
        |> json_values()
    end

    @doc "The other claims of `token` as JSON values."
    @spec claim_map(t()) :: map()
    def claim_map(%__MODULE__{claims: claims}), do: json_values(claims)

    @doc false
    @spec json_values(map()) :: map()
    def json_values(map) do
        for {key, value} <- map, value != nil, into: %{} do
            {key, if(match?(%DateTime{}, value), do: DateTime.to_unix(value), else: value)}
        end
    end

    @doc """
    `token` filled from the verified `claims` of a token string
    (java-jwt-models: `populate`): the standard fields, the other claims, and
    all of them as they came in `parsed`.
    """
    @spec populate(t(), map()) :: t()
    def populate(%__MODULE__{} = token, claims) do
        %{
            token
            | subject: claims["sub"],
                audience: audience(claims["aud"]),
                jwt_id: claims["jti"],
                not_before: date(claims["nbf"]),
                expires_at: date(claims["exp"]),
                issued_at: date(claims["iat"]),
                claims: Map.drop(claims, @rfc_claims),
                parsed: claims
        }
    end

    defp audience(nil), do: nil
    defp audience(audience) when is_binary(audience), do: [audience]
    defp audience(audience) when is_list(audience), do: audience

    defp date(nil), do: nil
    defp date(seconds) when is_integer(seconds), do: DateTime.from_unix!(seconds)
    defp date(seconds) when is_float(seconds), do: seconds |> trunc() |> DateTime.from_unix!()

    @doc "Raises `SetmyInfo.Jwt.NotParsedError` unless `token` was parsed."
    @spec validate_for_parsing!(t()) :: :ok
    def validate_for_parsing!(%__MODULE__{parsed: nil}), do: raise(NotParsedError)
    def validate_for_parsing!(%__MODULE__{}), do: :ok

    @doc "The parsed claim `key` as text, or `nil`."
    @spec claim_as_string(t(), String.t()) :: String.t() | nil
    def claim_as_string(token, key), do: claim(token, key, &is_binary/1)

    @doc "The parsed claim `key` as a list of texts, or `nil`."
    @spec claim_as_string_list(t(), String.t()) :: [String.t()] | nil
    def claim_as_string_list(token, key), do: claim(token, key, &texts?/1)

    defp texts?(values), do: is_list(values) and Enum.all?(values, &is_binary/1)

    @doc "The parsed claim `key` as a boolean, or `nil`."
    @spec claim_as_boolean(t(), String.t()) :: boolean() | nil
    def claim_as_boolean(token, key), do: claim(token, key, &is_boolean/1)

    @doc "The parsed claim `key` as an integer, or `nil`."
    @spec claim_as_integer(t(), String.t()) :: integer() | nil
    def claim_as_integer(token, key), do: claim(token, key, &is_integer/1)

    @doc "The parsed claim `key` as a float (an integer claim too), or `nil`."
    @spec claim_as_float(t(), String.t()) :: float() | nil
    def claim_as_float(token, key) do
        case claim(token, key, &is_number/1) do
            nil -> nil
            number -> number / 1
        end
    end

    @doc "The parsed claim `key`, a NumericDate, as a `DateTime`, or `nil`."
    @spec claim_as_date(t(), String.t()) :: DateTime.t() | nil
    def claim_as_date(token, key), do: token |> claim(key, &is_number/1) |> date()

    defp claim(token, key, type?) do
        validate_for_parsing!(token)
        value = token.parsed[key]
        if value != nil and type?.(value), do: value, else: nil
    end
end
