defmodule SetmyInfo.Cryptography.Jws do
    @moduledoc """
    The signature algorithms of JSON Web Signature (RFC 7518 section 3, RFC
    8037), with OTP `:crypto` and `:public_key` only:

    | Algorithm               | Key                                                        |
    |-------------------------|------------------------------------------------------------|
    | `HS256` `HS384` `HS512` | a secret, at least 32 / 48 / 64 bytes (the hash size)      |
    | `RS256` `RS384` `RS512` | RSA, at least 2048 bits, PKCS #1 v1.5                      |
    | `ES256` `ES384` `ES512` | EC on P-256 / P-384 / P-521, the signature as `r` and `s`  |
    | `EdDSA`                 | Ed25519, raw 32 bytes (`SetmyInfo.Cryptography.Signing`)   |

    `sign/3` and `verify/4` take the key in the form `decode_private_key/1`
    and `decode_public_key/1` return: PEM, DER and raw Ed25519 bytes are read
    into it. A key of the wrong kind or size for the algorithm is refused
    (`check_key/3`): an ES256 signature is never checked with a P-384 key, an
    HMAC is never made with a short secret.
    """

    require Record

    Record.defrecordp(
        :ec_private_key,
        :ECPrivateKey,
        Record.extract(:ECPrivateKey, from_lib: "public_key/include/public_key.hrl")
    )

    alias SetmyInfo.Cryptography.Signing

    @algorithms ~w(HS256 HS384 HS512 RS256 RS384 RS512 ES256 ES384 ES512 EdDSA)
    @digests %{"256" => :sha256, "384" => :sha384, "512" => :sha512}
    @hmac_min_bytes %{"256" => 32, "384" => 48, "512" => 64}
    @rsa_min_bits 2048

    # Curve, by OID and by name, and the byte size of r and s.
    @curves %{
        "256" => {{1, 2, 840, 10_045, 3, 1, 7}, :secp256r1, 32},
        "384" => {{1, 3, 132, 0, 34}, :secp384r1, 48},
        "512" => {{1, 3, 132, 0, 35}, :secp521r1, 66}
    }
    @ed25519 {1, 3, 101, 112}

    @type algorithm :: String.t()
    @type key :: term()

    @doc "The supported `alg` names."
    @spec algorithms() :: [algorithm()]
    def algorithms, do: @algorithms

    @doc "Whether `algorithm` is one of `algorithms/0`."
    @spec supported?(term()) :: boolean()
    def supported?(algorithm), do: algorithm in @algorithms

    @doc "The signature of `input` with the private key (or secret) `key`."
    @spec sign(algorithm(), binary(), key()) :: binary()
    def sign(algorithm, input, key) do
        :ok = check_key!(algorithm, key, :private)
        do_sign(algorithm, input, key)
    end

    @doc "Whether `signature` is `input`'s, by the public key (or secret) `key`."
    @spec verify(algorithm(), binary(), binary(), key()) :: boolean()
    def verify(algorithm, input, signature, key) do
        :ok = check_key!(algorithm, key, :public)
        do_verify(algorithm, input, signature, key)
    end

    @doc """
    `:ok` when `key` fits `algorithm` for `use` (`:private` signs, `:public`
    verifies; HMAC uses the same secret for both), `{:error, message}` otherwise.
    """
    @spec check_key(algorithm(), key(), :private | :public) :: :ok | {:error, String.t()}
    def check_key("HS" <> size = algorithm, key, _use) when is_map_key(@hmac_min_bytes, size) do
        min = Map.fetch!(@hmac_min_bytes, size)

        if is_binary(key) and byte_size(key) >= min,
            do: :ok,
            else: {:error, "#{algorithm} needs a secret of at least #{min} bytes"}
    end

    def check_key("RS" <> size = algorithm, key, use) when is_map_key(@digests, size) do
        bits =
            case {use, key} do
                {:private,
                 {:RSAPrivateKey, _version, modulus, _exponent, _d, _p, _q, _dp, _dq, _qi, _other}} ->
                  modulus_bits(modulus)

                {:public, {:RSAPublicKey, modulus, _exponent}} ->
                    modulus_bits(modulus)

                _other ->
                    nil
            end

        cond do
            bits == nil ->
                {:error, "#{algorithm} needs an RSA #{use} key"}

            bits < @rsa_min_bits ->
                {:error, "#{algorithm} needs an RSA key of at least #{@rsa_min_bits} bits"}

            true ->
                :ok
        end
    end

    def check_key("ES" <> size = algorithm, key, use) when is_map_key(@curves, size) do
        {oid, name, _bytes} = Map.fetch!(@curves, size)

        if curve(key, use) in [oid, name],
            do: :ok,
            else: {:error, "#{algorithm} needs an EC #{use} key on #{name}"}
    end

    def check_key("EdDSA", key, _use) when is_binary(key) and byte_size(key) == 32, do: :ok
    def check_key("EdDSA", _key, use), do: {:error, "EdDSA needs a raw 32 byte Ed25519 #{use} key"}

    def check_key(algorithm, _key, _use),
        do: {:error, "algorithm #{inspect(algorithm)} is not supported"}

    @doc "`check_key/3` that raises `ArgumentError` with the message."
    @spec check_key!(algorithm(), key(), :private | :public) :: :ok
    def check_key!(algorithm, key, use) do
        with {:error, message} <- check_key(algorithm, key, use), do: raise(ArgumentError, message)
    end

    @doc """
    A private key from the bytes of a key file: PEM (PKCS #8 `PRIVATE KEY`,
    `RSA PRIVATE KEY`, `EC PRIVATE KEY`), DER (PKCS #8, PKCS #1, SEC 1) or a
    raw 32 byte Ed25519 key. `{:ok, key}` or `:error`.
    """
    @spec decode_private_key(binary()) :: {:ok, key()} | :error
    def decode_private_key("-----BEGIN" <> _rest = pem) do
        case :public_key.pem_decode(pem) do
            [entry | _rest] -> pem_entry(entry) |> private_key()
            [] -> :error
        end
    end

    def decode_private_key(<<raw::binary-size(32)>>), do: {:ok, raw}

    def decode_private_key(der) when is_binary(der) do
        Enum.find_value([:PrivateKeyInfo, :RSAPrivateKey, :ECPrivateKey], :error, fn type ->
            case der(type, der) |> private_key() do
                {:ok, key} -> {:ok, key}
                :error -> nil
            end
        end)
    end

    @doc """
    A public key from the bytes of a key file: PEM (`PUBLIC KEY`,
    `RSA PUBLIC KEY`), DER (SubjectPublicKeyInfo) or a raw 32 byte Ed25519
    key. `{:ok, key}` or `:error`.
    """
    @spec decode_public_key(binary()) :: {:ok, key()} | :error
    def decode_public_key("-----BEGIN" <> _rest = pem) do
        case :public_key.pem_decode(pem) do
            [entry | _rest] -> pem_entry(entry) |> public_key()
            [] -> :error
        end
    end

    def decode_public_key(<<raw::binary-size(32)>>), do: {:ok, raw}

    def decode_public_key(der) when is_binary(der),
        do: pem_entry({:SubjectPublicKeyInfo, der, :not_encrypted}) |> public_key()

    defp pem_entry(entry) do
        {:ok, :public_key.pem_entry_decode(entry)}
    rescue
        _error -> :error
    end

    defp der(type, der) do
        {:ok, :public_key.der_decode(type, der)}
    rescue
        _error -> :error
    end

    defp private_key({:ok, {:RSAPrivateKey, _, _, _, _, _, _, _, _, _, _} = key}), do: {:ok, key}

    defp private_key({:ok, key}) when Record.is_record(key, :ECPrivateKey) do
        if ec_private_key(key, :parameters) in [{:namedCurve, @ed25519}, {:namedCurve, :ed25519}],
            do: {:ok, ec_private_key(key, :privateKey)},
            else: {:ok, key}
    end

    defp private_key(_other), do: :error

    defp public_key({:ok, {:RSAPublicKey, _modulus, _exponent} = key}), do: {:ok, key}

    defp public_key({:ok, {{:ECPoint, point}, {:namedCurve, curve}} = key}) do
        if curve in [@ed25519, :ed25519], do: {:ok, point}, else: {:ok, key}
    end

    defp public_key(_other), do: :error

    defp modulus_bits(modulus) when is_integer(modulus),
        do: modulus |> :binary.encode_unsigned() |> bit_size()

    defp curve(key, :private) when Record.is_record(key, :ECPrivateKey) do
        case ec_private_key(key, :parameters) do
            {:namedCurve, curve} -> curve
            _other -> nil
        end
    end

    defp curve({{:ECPoint, _point}, {:namedCurve, curve}}, :public), do: curve
    defp curve(_key, _use), do: nil

    defp do_sign("HS" <> size, input, secret),
        do: :crypto.mac(:hmac, Map.fetch!(@digests, size), secret, input)

    defp do_sign("RS" <> size, input, key),
        do: :public_key.sign(input, Map.fetch!(@digests, size), key)

    defp do_sign("ES" <> size, input, key) do
        {_oid, _name, bytes} = Map.fetch!(@curves, size)
        der = :public_key.sign(input, Map.fetch!(@digests, size), key)
        {:"ECDSA-Sig-Value", r, s} = :public_key.der_decode(:"ECDSA-Sig-Value", der)
        <<r::unsigned-big-integer-size(bytes * 8), s::unsigned-big-integer-size(bytes * 8)>>
    end

    defp do_sign("EdDSA", input, key), do: Signing.sign(input, key)

    defp do_verify("HS" <> _size = algorithm, input, signature, secret) do
        expected = do_sign(algorithm, input, secret)
        byte_size(signature) == byte_size(expected) and :crypto.hash_equals(signature, expected)
    end

    defp do_verify("RS" <> size, input, signature, key),
        do: :public_key.verify(input, Map.fetch!(@digests, size), signature, key)

    defp do_verify("ES" <> size, input, signature, key) do
        {_oid, _name, bytes} = Map.fetch!(@curves, size)
        bits = bytes * 8

        case signature do
            <<r::unsigned-big-integer-size(^bits), s::unsigned-big-integer-size(^bits)>> ->
                der = :public_key.der_encode(:"ECDSA-Sig-Value", {:"ECDSA-Sig-Value", r, s})
                :public_key.verify(input, Map.fetch!(@digests, size), der, key)

            _other_size ->
                false
        end
    end

    defp do_verify("EdDSA", input, signature, key), do: Signing.verify(input, signature, key)
end
