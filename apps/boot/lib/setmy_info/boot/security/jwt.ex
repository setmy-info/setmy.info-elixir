defmodule SetmyInfo.Boot.Security.Jwt do
    @moduledoc """
    JSON Web Tokens (RFC 7519), with OTP `:crypto` and the stdlib `JSON` only,
    signed with one of:

      * `HS256` (HMAC-SHA256, RFC 7518) - the key is a shared secret, a binary of
        at least 32 bytes; whoever checks tokens can also make them;
      * `EdDSA` (Ed25519, RFC 8037) - the key is `{:eddsa, public_key}` to verify
        and `{:eddsa, private_key}` to sign, raw 32 bytes each; services hold
        only the public key. `smi-pki-generate-signing-keys` makes a pair,
        `smi-jwt-create` signs tokens.

    `verify/3` accepts a token only when all of these hold:

      * three base64url parts, a header and a payload that are JSON objects;
      * header `alg` is the algorithm of the key - `none` and every other
        algorithm are refused, so a token cannot choose a weaker check than the
        one configured;
      * the signature matches, compared in constant time;
      * `exp` is present and in the future, `nbf` (when present) is not;
      * `iss` and `aud` match, when `:issuer` / `:audience` are given.

    The secret must be at least 32 bytes (256 bits, RFC 7518 section 3.2).
    Keycloak tokens are RS256 by default, verified against the realm's public
    keys: that is a separate verifier, added with Keycloak.
    """

    @min_secret_length 32

    @type reason ::
            :malformed
            | :unsupported_algorithm
            | :invalid_signature
            | :missing_expiration
            | :expired
            | :not_yet_valid
            | :invalid_issuer
            | :invalid_audience

    @type key :: binary() | {:eddsa, <<_::256>>}

    @doc """
    Signs `claims` (a map with string keys): `HS256` with a secret, `EdDSA`
    with `{:eddsa, private_key}`. For tests and local development: in
    production an identity provider or `smi-jwt-create` issues tokens.

        Jwt.sign(%{"sub" => "dev", "roles" => ["admin"], "tenantId" => "t1",
                   "exp" => System.os_time(:second) + 3600}, secret)
    """
    @spec sign(map(), key()) :: String.t()
    def sign(claims, key) when is_map(claims) do
        check_key!(key)
        input = encode_part(%{"alg" => algorithm(key), "typ" => "JWT"}) <> "." <> encode_part(claims)
        input <> "." <> Base.url_encode64(signature(key, input), padding: false)
    end

    @doc """
    Verifies `token` with `key` - a secret for `HS256`, `{:eddsa, public_key}`
    for `EdDSA`: `{:ok, claims}` or `{:error, reason}`.

    Options: `:issuer` and `:audience` (checked when not `nil` or `""`),
    `:now` (Unix seconds, default the system time).
    """
    @spec verify(String.t(), key(), keyword()) :: {:ok, map()} | {:error, reason()}
    def verify(token, key, opts \\ []) when is_binary(token) do
        check_key!(key)

        with {:ok, header, payload, signature, input} <- split(token),
             :ok <- check_algorithm(header, algorithm(key)),
             :ok <- check_signature(key, signature, input),
             :ok <-
                 check_time(payload, Keyword.get_lazy(opts, :now, fn -> System.os_time(:second) end)),
             :ok <- check_issuer(payload, opts[:issuer]),
             :ok <- check_audience(payload, opts[:audience]) do
            {:ok, payload}
        end
    end

    @doc """
    Raises `ArgumentError` unless `key` is usable: a secret of at least 32
    bytes, or `{:eddsa, key}` with a 32 byte key.
    """
    @spec check_key!(term()) :: :ok
    def check_key!({:eddsa, key}) when is_binary(key) and byte_size(key) == 32, do: :ok

    def check_key!({:eddsa, _key}),
        do: raise(ArgumentError, "the JWT EdDSA key must be 32 bytes (raw Ed25519)")

    def check_key!(secret), do: check_secret!(secret)

    @doc "Raises `ArgumentError` unless `secret` is a binary of at least 32 bytes."
    @spec check_secret!(term()) :: :ok
    def check_secret!(secret) when is_binary(secret) and byte_size(secret) >= @min_secret_length,
        do: :ok

    def check_secret!(_secret),
        do: raise(ArgumentError, "the JWT secret must be at least #{@min_secret_length} bytes")

    defp split(token) do
        with [header_part, payload_part, signature_part] <- String.split(token, "."),
             {:ok, header} <- decode_part(header_part),
             {:ok, payload} <- decode_part(payload_part),
             {:ok, signature} <- Base.url_decode64(signature_part, padding: false) do
            {:ok, header, payload, signature, header_part <> "." <> payload_part}
        else
            _malformed -> {:error, :malformed}
        end
    end

    defp decode_part(part) do
        with {:ok, json} <- Base.url_decode64(part, padding: false),
             {:ok, map} when is_map(map) <- JSON.decode(json) do
            {:ok, map}
        else
            _malformed -> :error
        end
    end

    defp encode_part(map), do: map |> JSON.encode!() |> Base.url_encode64(padding: false)

    defp algorithm({:eddsa, _key}), do: "EdDSA"
    defp algorithm(_secret), do: "HS256"

    defp signature({:eddsa, private_key}, input),
        do: :crypto.sign(:eddsa, :none, input, [private_key, :ed25519])

    defp signature(secret, input), do: :crypto.mac(:hmac, :sha256, secret, input)

    defp check_algorithm(%{"alg" => algorithm}, algorithm), do: :ok
    defp check_algorithm(_header, _algorithm), do: {:error, :unsupported_algorithm}

    defp check_signature({:eddsa, public_key}, signature, input) when byte_size(signature) == 64 do
        if :crypto.verify(:eddsa, :none, input, signature, [public_key, :ed25519]),
            do: :ok,
            else: {:error, :invalid_signature}
    end

    defp check_signature({:eddsa, _public_key}, _signature, _input),
        do: {:error, :invalid_signature}

    # :crypto.hash_equals/2 needs equal sizes; a signature of another size is wrong anyway.
    defp check_signature(secret, signature, input) do
        expected = signature(secret, input)

        if byte_size(signature) == byte_size(expected) and :crypto.hash_equals(signature, expected),
            do: :ok,
            else: {:error, :invalid_signature}
    end

    defp check_time(%{"exp" => exp} = payload, now) when is_number(exp) do
        cond do
            exp <= now -> {:error, :expired}
            is_number(payload["nbf"]) and payload["nbf"] > now -> {:error, :not_yet_valid}
            true -> :ok
        end
    end

    defp check_time(_payload, _now), do: {:error, :missing_expiration}

    defp check_issuer(_payload, issuer) when issuer in [nil, ""], do: :ok
    defp check_issuer(%{"iss" => issuer}, issuer), do: :ok
    defp check_issuer(_payload, _issuer), do: {:error, :invalid_issuer}

    defp check_audience(_payload, audience) when audience in [nil, ""], do: :ok
    defp check_audience(%{"aud" => audience}, audience), do: :ok

    defp check_audience(%{"aud" => audiences}, audience) when is_list(audiences) do
        if audience in audiences, do: :ok, else: {:error, :invalid_audience}
    end

    defp check_audience(_payload, _audience), do: {:error, :invalid_audience}
end
