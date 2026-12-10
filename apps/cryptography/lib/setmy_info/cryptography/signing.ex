defmodule SetmyInfo.Cryptography.Signing do
    @moduledoc """
    Asymmetric signatures with Ed25519 (EdDSA, RFC 8032), and JSON Web Tokens
    signed with it (`alg: EdDSA`, RFC 8037): the private key signs, the public
    key verifies, so a service can check tokens without being able to make them.

    Ed25519 is the strongest JOSE signature algorithm in common use: 128-bit
    security, deterministic signatures (no per-signature random number to get
    wrong), no weak parameter choices, small keys.

    Keys are raw bytes, 32 each, the natural `.bin` form:

      * private key - the 32 byte seed; keep it in a 0600 file, it signs;
      * public key  - 32 bytes; it is not secret, services and jwt.io need it.

    Outside tools (jwt.io, OpenSSL, Keycloak) read PEM: `public_key_to_pem/1`
    and `private_key_to_pem/1` write the standard SubjectPublicKeyInfo and
    PKCS #8 forms, `decode_public_key/1` reads PEM, hex or base64 back.
    """

    alias SetmyInfo.Commons.File.Operations
    alias SetmyInfo.Commons.String.Operations, as: StringOperations

    @key_length 32
    # DER prefixes of the Ed25519 OID 1.3.101.112: SubjectPublicKeyInfo (RFC 8410
    # section 4) and PKCS #8 OneAsymmetricKey (section 7); the 32 key bytes follow.
    @spki_prefix <<0x30, 0x2A, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x03, 0x21, 0x00>>
    @pkcs8_prefix <<0x30, 0x2E, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2B, 0x65, 0x70, 0x04,
                    0x22, 0x04, 0x20>>

    @type private_key :: <<_::256>>
    @type public_key :: <<_::256>>

    @doc "A new random key pair, `{private_key, public_key}`, 32 bytes each."
    @spec generate_key_pair() :: {private_key(), public_key()}
    def generate_key_pair do
        {public_key, private_key} = :crypto.generate_key(:eddsa, :ed25519)
        {private_key, public_key}
    end

    @doc "The public key of `private_key`."
    @spec public_key(private_key()) :: public_key()
    def public_key(<<_::binary-size(@key_length)>> = private_key) do
        {public_key, _private_key} = :crypto.generate_key(:eddsa, :ed25519, private_key)
        public_key
    end

    @doc """
    Writes a new key pair into two new binary files, raw 32 bytes each: the
    private key with mode 0600, the public key with mode 0644. Existing files
    are never overwritten. Returns `{:ok, {private_path, public_path}}`.
    """
    @spec generate_key_pair_files(Path.t(), Path.t()) ::
            {:ok, {Path.t(), Path.t()}} | {:error, term()}
    def generate_key_pair_files(private_path, public_path) do
        {private_key, public_key} = generate_key_pair()

        with :ok <- absent(public_path),
             {:ok, private_path} <- Operations.create_file(private_path, private_key, mode: 0o600),
             {:ok, public_path} <- Operations.create_file(public_path, public_key, mode: 0o644) do
            {:ok, {private_path, public_path}}
        end
    end

    defp absent(path), do: if(File.exists?(path), do: {:error, :eexist}, else: :ok)

    @doc "The Ed25519 signature (64 bytes) of `message`."
    @spec sign(binary(), private_key()) :: binary()
    def sign(message, <<_::binary-size(@key_length)>> = private_key),
        do: :crypto.sign(:eddsa, :none, message, [private_key, :ed25519])

    @doc "Whether `signature` is the signature of `message` by the owner of `public_key`."
    @spec verify(binary(), binary(), public_key()) :: boolean()
    def verify(message, signature, <<_::binary-size(@key_length)>> = public_key)
        when byte_size(signature) == 64,
        do: :crypto.verify(:eddsa, :none, message, signature, [public_key, :ed25519])

    def verify(_message, _signature, _public_key), do: false

    @doc """
    `claims` (a map with string keys) as a signed JWT, header
    `{"alg":"EdDSA","typ":"JWT"}`. Verify it with the public key, on jwt.io
    with the PEM of `public_key_to_pem/1`.
    """
    @spec jwt(map(), private_key()) :: String.t()
    def jwt(claims, private_key) when is_map(claims) do
        input = encode_part(%{"alg" => "EdDSA", "typ" => "JWT"}) <> "." <> encode_part(claims)
        input <> "." <> Base.url_encode64(sign(input, private_key), padding: false)
    end

    @doc """
    Seconds of a duration as `smi-jwt-create --expires` takes it: a number
    with an optional unit - `s`, `m`, `h`, `d`, `w` or `y` (365.25 days).
    `{:ok, seconds}` or `:error`.

        iex> SetmyInfo.Cryptography.Signing.duration_seconds("100y")
        {:ok, 3_155_760_000}

        iex> SetmyInfo.Cryptography.Signing.duration_seconds("3600")
        {:ok, 3600}
    """
    @spec duration_seconds(String.t()) :: {:ok, pos_integer()} | :error
    def duration_seconds(text) when is_binary(text) do
        units = %{
            "" => 1,
            "s" => 1,
            "m" => 60,
            "h" => 3600,
            "d" => 86_400,
            "w" => 604_800,
            "y" => 31_557_600
        }

        case Regex.run(~r/^([1-9][0-9]*)([smhdwy]?)$/, String.trim(text)) do
            [_text, number, unit] -> {:ok, String.to_integer(number) * Map.fetch!(units, unit)}
            nil -> :error
        end
    end

    defp encode_part(map), do: map |> JSON.encode!() |> Base.url_encode64(padding: false)

    @doc ~S"""
    The public key as PEM, `-----BEGIN PUBLIC KEY-----`, the form jwt.io and
    `openssl pkey -pubin` read.
    """
    @spec public_key_to_pem(public_key()) :: String.t()
    def public_key_to_pem(<<_::binary-size(@key_length)>> = public_key),
        do: pem("PUBLIC KEY", @spki_prefix <> public_key)

    @doc "The private key as PKCS #8 PEM, `-----BEGIN PRIVATE KEY-----`, as OpenSSL writes it."
    @spec private_key_to_pem(private_key()) :: String.t()
    def private_key_to_pem(<<_::binary-size(@key_length)>> = private_key),
        do: pem("PRIVATE KEY", @pkcs8_prefix <> private_key)

    defp pem(label, der),
        do: "-----BEGIN #{label}-----\n#{Base.encode64(der)}\n-----END #{label}-----\n"

    @doc """
    The raw 32 byte public key from text, as it is kept in YAML or an
    environment variable: PEM, or hex, or base64 (standard or URL-safe), of
    either the raw key or its SubjectPublicKeyInfo DER. `{:ok, key}` or `:error`.
    """
    @spec decode_public_key(String.t()) :: {:ok, public_key()} | :error
    def decode_public_key(text) when is_binary(text) do
        text = String.trim(text)

        candidates =
            if String.starts_with?(text, "-----BEGIN PUBLIC KEY-----"),
                do: [pem_body(text)],
                else: [StringOperations.hex_to_binary(text), StringOperations.base64_to_binary(text)]

        Enum.find_value(candidates, :error, fn
            {:ok, <<key::binary-size(@key_length)>>} -> {:ok, key}
            {:ok, @spki_prefix <> <<key::binary-size(@key_length)>>} -> {:ok, key}
            _other -> nil
        end)
    end

    def decode_public_key(_text), do: :error

    defp pem_body(text) do
        text
        |> String.replace(~r/-----(BEGIN|END) PUBLIC KEY-----/, "")
        |> StringOperations.base64_to_binary()
    end
end
