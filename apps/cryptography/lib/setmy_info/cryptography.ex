defmodule SetmyInfo.Cryptography do
    @moduledoc """
    Building blocks for an envelope-encryption key hierarchy: secure random
    bytes, and derivation of a user's key-encryption key (`USER_KEK`) from
    their password, a per-user salt and the system pepper.

    ## The key hierarchy

        password ─┐
        pepper ───┴─ HMAC-SHA256 ─┐
        salt ─────────────────────┴─ Argon2id ─> USER_KEK ─ wraps ─> DEK ─ encrypts ─> data

    * **DEK** (data encryption key) - random, 32 bytes, encrypts the user's
      data (AES-256-GCM). Stored only wrapped.
    * **USER_KEK** - derived on demand by `derive_user_kek/4`, never stored.
      Wraps and unwraps the DEK.
    * **salt** - random, per user, at least 16 bytes. Not secret: stored next
      to the wrapped DEK.
    * **pepper** - random, system-wide, at least 32 bytes. Secret: kept out of
      the database (environment, secrets manager, HSM), so a stolen database
      alone is not enough for an offline password guessing attack.

    A password change re-wraps the DEK under the new `USER_KEK`; the data
    itself is not re-encrypted. Wrapping and payload encryption with
    `:crypto.crypto_one_time_aead/7` are shown end to end in this app's test
    suite (`test/support/envelope.exs`, `test/unit/key_hierarchy_test.exs`).

    ## Generating the pepper, a master key and a salt

    `generate_key_file/2` (a key, for example a master key),
    `generate_pepper_file/2` and `generate_salt_file/2` write 32 random bytes
    to a new file with mode `0600`, as raw bytes or as lower-case hex text.
    The pepper and a master key are made once per system, then moved where
    secrets live (secrets manager, HSM, protected directory); they never
    belong in the database. A salt is not secret, and 32 bytes is twice the
    16 a salt needs.

    ## Function names

    `random_bytes/0,1` is the main name: Elixir names say what they return,
    like `:crypto.strong_rand_bytes/1` and `Base.encode64/1`. The
    `srand*` functions are kept as requested and delegate to it. Beware that
    in C, Ruby, Perl and PHP `srand` means *seed* the random generator: a
    reader expecting that may misread `srand(16)` as seeding with 16. A
    size in the name (`srand32`) is unusual in Elixir; `random_bytes(32)`
    states the same with an argument.
    """

    alias SetmyInfo.Commons.File.Operations

    @default_random_bytes 32
    @aes_key_length 32
    @gcm_nonce_length 12
    @gcm_tag_length 16
    @envelope_version 1
    @min_user_kek_length 16
    @min_salt_length 16
    @min_pepper_length 32
    @dek_sys_aad "dek_sys_v1"
    @data_aad "data_v1"

    # Argon2id with RFC 9106's second recommended parameter set (64 MiB,
    # 3 passes, 4 lanes). These numbers are part of every derived key: change
    # one and every existing USER_KEK changes with it, so every wrapped DEK
    # becomes unreadable. Store a parameter-set version next to the wrapped DEK
    # before ever changing them, and re-wrap at the next login.
    @default_kdf_options [length: 32, t_cost: 3, m_cost: 16, parallelism: 4, normalize: true]

    @type kdf_option ::
            {:length, pos_integer()}
            | {:t_cost, pos_integer()}
            | {:m_cost, pos_integer()}
            | {:parallelism, pos_integer()}
            | {:normalize, boolean()}

    @doc """
    Cryptographically secure random bytes, from `:crypto.strong_rand_bytes/1`
    (the OS CSPRNG via OpenSSL). `length` defaults to 32.

        iex> byte_size(SetmyInfo.Cryptography.random_bytes(16))
        16
    """
    @spec random_bytes(non_neg_integer()) :: binary()
    def random_bytes(length \\ @default_random_bytes)

    def random_bytes(length) when is_integer(length) and length >= 0,
        do: :crypto.strong_rand_bytes(length)

    def random_bytes(length),
        do: raise(ArgumentError, "length must be a non-negative integer, got: #{inspect(length)}")

    @doc "Same as `random_bytes/1`. 32 bytes when called without a length."
    @spec srand(non_neg_integer()) :: binary()
    def srand(length \\ @default_random_bytes), do: random_bytes(length)

    @doc "32 secure random bytes. Same as `random_bytes(32)`."
    @spec srand32() :: binary()
    def srand32, do: random_bytes(32)

    @doc "64 secure random bytes. Same as `random_bytes(64)`."
    @spec srand64() :: binary()
    def srand64, do: random_bytes(64)

    @typedoc "How a key file holds the key: raw bytes, or lower-case hex text."
    @type key_file_format :: :binary | :hex

    @type key_file_option :: {:format, key_file_format()} | {:length, pos_integer()}

    @type key_file_result :: {:ok, Path.t()} | {:error, File.posix() | atom()}

    @doc """
    Generates a random secret with `random_bytes/1` and saves it to the new
    file `path`. Returns `{:ok, path}`, or `{:error, reason}` with a
    `File` error reason; the secret itself is never returned.

        generate_key_file("/secure/pepper.bin")                  # 32 raw bytes
        generate_key_file("/secure/pepper.hex", format: :hex)    # 64 hex characters
        generate_key_file("/secure/master.key", length: 64)      # 64 raw bytes

    Options:

    * `:format` - `:binary` (default) writes the raw bytes; `:hex` writes
      lower-case hex text, with no trailing newline, so that
      `Base.decode16!(File.read!(path), case: :lower)` gives the bytes back.
    * `:length` - bytes of secret, default 32 (at least 16).

    The file is written with `SetmyInfo.Commons.File.Operations.create_file/3`
    and `mode: 0o600`, which also saves computed keys (`password_hmac/3`,
    `argon2id_kdf/3`) the same way. The file must not exist yet: `{:error, :eexist}` otherwise. Overwriting
    a pepper or a master key would make everything derived from or wrapped
    under the old one unreadable, so replacing one is left to a deliberate
    step. The directory must exist (`{:error, :enoent}` otherwise). The file
    is created with mode `0600` before the secret is written into it.
    `generate_pepper_file/2` and `generate_salt_file/2` are the same
    function under the names of what is generated.
    """
    @spec generate_key_file(Path.t(), [key_file_option()]) :: key_file_result()
    def generate_key_file(path, opts \\ []) do
        options = Keyword.validate!(opts, format: :binary, length: @default_random_bytes)
        check_length!(options[:length])

        content = options[:length] |> random_bytes() |> encode_key(options[:format])
        Operations.create_file(path, content, mode: 0o600)
    end

    @doc "Generates the system pepper into a new file. Same as `generate_key_file/2`."
    @spec generate_pepper_file(Path.t(), [key_file_option()]) :: key_file_result()
    def generate_pepper_file(path, opts \\ []), do: generate_key_file(path, opts)

    @doc false
    @deprecated "Use generate_key_file/2"
    @spec generate_master_key_file(Path.t(), [key_file_option()]) :: key_file_result()
    def generate_master_key_file(path, opts \\ []), do: generate_key_file(path, opts)

    @doc "Generates a salt into a new file. Same as `generate_key_file/2`."
    @spec generate_salt_file(Path.t(), [key_file_option()]) :: key_file_result()
    def generate_salt_file(path, opts \\ []), do: generate_key_file(path, opts)

    defp encode_key(bytes, :binary), do: bytes
    defp encode_key(bytes, :hex), do: Base.encode16(bytes, case: :lower)

    defp encode_key(_bytes, format),
        do: raise(ArgumentError, "format must be :binary or :hex, got: #{inspect(format)}")

    @doc """
    Derives a user's key-encryption key from `password`, their `salt` and the
    system `pepper`. 32 bytes by default (an AES-256 key); `length:` sets
    another size, at least 16 bytes:

        derive_user_kek(password, salt, pepper)              # 32 bytes
        derive_user_kek(password, salt, pepper, length: 64)  # 64 bytes

    The length is an input to Argon2, not a cut of a longer output: the
    64-byte key does not start with the 32-byte key, they are unrelated
    values. Like the cost parameters, choose it once - a different `length:`
    derives a different key, and DEKs wrapped under the old one stay wrapped.
    To get several keys from one password (say, a KEK and a separate
    verifier), derive 64 bytes and split them, or derive with HKDF from the
    32-byte key.

    Returns the key as raw bytes, not as hex or Base64 text. Encoding it,
    if ever needed (`Base.encode16/1`, `Base.encode64/1`), is the caller's
    decision. `argon2_elixir` itself answers in hex; that is decoded here.

    Deterministic: the same inputs and options always give the same key, which
    is what makes it possible to unwrap a DEK wrapped at an earlier login.

    1. The password is normalized to Unicode NFC when it is valid UTF-8, so
       "é" typed as one code point or as "e" + combining accent gives the same
       key. Bytes that are not UTF-8 are used as they are. `normalize: false`
       turns this off - decide once, because it changes the derived keys.
    2. `HMAC-SHA256(pepper, password)` mixes in the pepper (`password_hmac/3`). An HMAC rather than
       a concatenation: `"ab" <> "c"` and `"a" <> "bc"` cannot collide, and
       the result is 32 bytes whatever the password length.
    3. Argon2id over that with the salt gives the key (`argon2id_kdf/3`).

    All Argon2 parameters are passed explicitly; nothing is read from
    `config :argon2_elixir`, which would otherwise change every key.

    Options: `:length` (bytes, default 32, at least 16), `:t_cost` (passes,
    default 3), `:m_cost` (memory as a power of two in KiB, default 16 =
    64 MiB), `:parallelism` (default 4), `:normalize` (default `true`).

    Raises `ArgumentError` for a non-binary input, an empty password, a salt
    shorter than 16 bytes, a pepper shorter than 32 bytes or a `length:`
    below 16.
    """
    @spec derive_user_kek(binary(), binary(), binary(), [kdf_option()]) :: binary()
    def derive_user_kek(password, salt, pepper, opts \\ []) do
        options = Keyword.validate!(opts, @default_kdf_options)
        {hmac_options, kdf_options} = Keyword.split(options, [:normalize])
        check_length!(options[:length])
        check_binary!(salt, "salt", @min_salt_length)

        password |> password_hmac(pepper, hmac_options) |> argon2id_kdf(salt, kdf_options)
    end

    @doc """
    Step 1 and 2 of `derive_user_kek/4` alone: `HMAC-SHA256(pepper, password)`,
    the password normalized to Unicode NFC first when it is valid UTF-8.
    Returns 32 raw bytes, the `secret` for `argon2id_kdf/3`:

        password |> password_hmac(pepper) |> argon2id_kdf(salt)   # == derive_user_kek(password, salt, pepper)

    The result stands in for the password plus the pepper: keep it as secret
    as both. Options: `:normalize` (default `true`). Raises `ArgumentError` for
    a non-binary input, an empty password or a pepper shorter than 32 bytes.
    """
    @spec password_hmac(binary(), binary(), [{:normalize, boolean()}]) :: binary()
    def password_hmac(password, pepper, opts \\ []) do
        options = Keyword.validate!(opts, normalize: true)
        check_binary!(password, "password", 1)
        check_binary!(pepper, "pepper", @min_pepper_length)

        :crypto.mac(:hmac, :sha256, pepper, normalize(password, options[:normalize]))
    end

    @doc """
    Step 3 of `derive_user_kek/4` alone: Argon2id over `secret` with `salt`,
    with the same explicit parameters and defaults. Returns `length:` raw
    bytes, 32 by default:

        hmac |> argon2id_kdf(salt)               # 32 bytes, the USER_KEK
        hmac |> argon2id_kdf(salt, length: 64)   # 64 bytes

    Options: `:length` (bytes, default 32, at least 16), `:t_cost` (default 3),
    `:m_cost` (default 16 = 64 MiB), `:parallelism` (default 4). Raises
    `ArgumentError` for a non-binary input, an empty secret, a salt shorter
    than 16 bytes or a `length:` below 16.
    """
    @spec argon2id_kdf(binary(), binary(), [kdf_option()]) :: binary()
    def argon2id_kdf(secret, salt, opts \\ []) do
        options = Keyword.validate!(opts, Keyword.delete(@default_kdf_options, :normalize))
        check_length!(options[:length])
        check_binary!(secret, "secret", 1)
        check_binary!(salt, "salt", @min_salt_length)

        secret
        |> Argon2.Base.hash_password(salt,
            t_cost: options[:t_cost],
            m_cost: options[:m_cost],
            parallelism: options[:parallelism],
            argon2_type: 2,
            hashlen: options[:length],
            format: :raw_hash
        )
        |> Base.decode16!(case: :lower)
    end

    @doc "Same as `derive_user_kek/4`."
    @spec user_kek(binary(), binary(), binary(), [kdf_option()]) :: binary()
    def user_kek(password, salt, pepper, opts \\ []),
        do: derive_user_kek(password, salt, pepper, opts)

    @doc """
    Encrypts `plaintext` with AES-256-GCM under the 32-byte `key`, with a
    fresh random 96-bit nonce. Returns the envelope, one binary that holds
    everything decrypting needs except the key and the `aad`:

        <<version::8, nonce::binary-12, tag::binary-16, ciphertext::binary>>

    `aad` (additional authenticated data, default `""`) is not encrypted but
    is authenticated: decrypting with a different `aad` fails. Binding the
    purpose and the owner (`"dek_user_v1"`, `"user:42|dek"`) stops an
    envelope from being swapped to another user or field.

        wrapped_dek = aes_256_gcm_encrypt(user_kek, dek, "dek_user_v1")
        {:ok, ^dek} = aes_256_gcm_decrypt(user_kek, wrapped_dek, "dek_user_v1")

    The same as `aes_256_gcm_encrypt_with_nonce/4` with `random_bytes(12)`:
    GCM's security rests on a key never seeing the same nonce twice, and
    random 96-bit nonces stay safe for about 2^32 encryptions per key.
    Raises `ArgumentError` for a key that is not 32 bytes or a non-binary
    input.
    """
    @spec aes_256_gcm_encrypt(binary(), binary(), binary()) :: binary()
    def aes_256_gcm_encrypt(key, plaintext, aad \\ ""),
        do: aes_256_gcm_encrypt_with_nonce(key, random_bytes(@gcm_nonce_length), plaintext, aad)

    @doc """
    `aes_256_gcm_encrypt/3` with the 12-byte `nonce` given by the caller, for
    known-answer tests and reproducible examples. The caller must then make
    sure a key never sees the same nonce twice: reusing one reveals the XOR
    of the plaintexts and lets the tag be forged. Raises `ArgumentError` for
    a key that is not 32 bytes, a nonce that is not 12 bytes or a non-binary
    input.
    """
    @spec aes_256_gcm_encrypt_with_nonce(binary(), binary(), binary(), binary()) :: binary()
    def aes_256_gcm_encrypt_with_nonce(key, nonce, plaintext, aad \\ "") do
        check_size!(key, "key", @aes_key_length)
        check_size!(nonce, "nonce", @gcm_nonce_length)
        check_binary!(plaintext, "plaintext", 0)
        check_binary!(aad, "aad", 0)

        {ciphertext, tag} =
            :crypto.crypto_one_time_aead(
                :aes_256_gcm,
                key,
                nonce,
                plaintext,
                aad,
                @gcm_tag_length,
                true
            )

        <<@envelope_version, nonce::binary, tag::binary, ciphertext::binary>>
    end

    @doc """
    Decrypts an envelope of `aes_256_gcm_encrypt/3` with the 32-byte `key`
    and the same `aad` (default `""`). Returns `{:ok, plaintext}`, or `:error`
    for every failure - wrong key, wrong `aad`, tampering, malformed or
    truncated envelope - without saying which. Raises `ArgumentError` for a
    key that is not 32 bytes or a non-binary input.
    """
    @spec aes_256_gcm_decrypt(binary(), binary(), binary()) :: {:ok, binary()} | :error
    def aes_256_gcm_decrypt(key, envelope, aad \\ "") do
        check_size!(key, "key", @aes_key_length)
        check_binary!(envelope, "envelope", 0)
        check_binary!(aad, "aad", 0)

        case envelope do
            <<@envelope_version, nonce::binary-size(@gcm_nonce_length),
                tag::binary-size(@gcm_tag_length), ciphertext::binary>> ->
                case :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, ciphertext, aad, tag, false) do
                    :error -> :error
                    plaintext -> {:ok, plaintext}
                end

            _malformed ->
                :error
        end
    end

    @type data_option :: {:dek_aad, binary()} | {:data_aad, binary()}

    @doc """
    Unwraps the DEK: decrypts `wrapped_dek` with the 32-byte `master_key`
    and `aad` (default `"dek_sys_v1"`). Returns `{:ok, dek}`, or `:error`
    for a wrong key, a wrong `aad` or a damaged envelope.

        wrapped_dek_sys = aes_256_gcm_encrypt(master_key, dek, "dek_sys_v1")
        {:ok, ^dek} = unwrap_dek(master_key, wrapped_dek_sys)
    """
    @spec unwrap_dek(binary(), binary(), binary()) :: {:ok, binary()} | :error
    def unwrap_dek(master_key, wrapped_dek, aad \\ @dek_sys_aad),
        do: aes_256_gcm_decrypt(master_key, wrapped_dek, aad)

    @doc """
    Decrypts the data `envelope` with the DEK unwrapped from `wrapped_dek`
    by `master_key`: `unwrap_dek/3`, then `aes_256_gcm_decrypt/3`. Returns
    `{:ok, content}` - a binary, as the content can be text or anything
    else - or `:error` when either step fails, without saying which.

    Options, both in one keyword list:

      * `:dek_aad` - the AAD of `wrapped_dek`, default `"dek_sys_v1"`
      * `:data_aad` - the AAD of `envelope`, default `"data_v1"`

    The defaults match `smi-pki-data-encrypt`:

        {:ok, content} = decrypt_data(master_key, wrapped_dek_sys, envelope)
        {:ok, content} = decrypt_data(master_key, wrapped_dek_sys, envelope, data_aad: "invoice_v1")
        {:ok, content} = decrypt_data(master_key, wrapped, envelope, dek_aad: "dek_v2", data_aad: "data_v2")

    For text, `SetmyInfo.Commons.String.Operations.binary_to_text/1` checks
    that the content is UTF-8. Raises `ArgumentError` for a key that is not
    32 bytes, a non-binary input or an unknown option.
    """
    @spec decrypt_data(binary(), binary(), binary(), [data_option()]) :: {:ok, binary()} | :error
    def decrypt_data(master_key, wrapped_dek, envelope, opts \\ []) do
        options = Keyword.validate!(opts, dek_aad: @dek_sys_aad, data_aad: @data_aad)

        with {:ok, dek} <- unwrap_dek(master_key, wrapped_dek, options[:dek_aad]) do
            aes_256_gcm_decrypt(dek, envelope, options[:data_aad])
        end
    end

    @doc """
    `decrypt_data/4` of the encrypted file at `path`, for example a
    `hello.txt.enc` of `smi-pki-data-encrypt` or `smi-pki-data-encrypt-dir`.
    `master_key` and `wrapped_dek` are the binaries themselves, not file
    names: a service holds the master key in memory and reads the wrapped
    DEK from its store. Nothing is written, the plaintext and the DEK stay
    in memory.

    Returns `{:ok, content}` (a binary), `{:error, reason}` when the file
    cannot be read (`:enoent`, `:eacces`, ... as `File.read/1` gives), or
    `:error` when decrypting fails. Takes the options of `decrypt_data/4`.

        {:ok, content} = decrypt_data_file("hello.txt.enc", master_key, wrapped_dek_sys)
        {:ok, text} = SetmyInfo.Commons.String.Operations.binary_to_text(content)
    """
    @spec decrypt_data_file(Path.t(), binary(), binary(), [data_option()]) ::
              {:ok, binary()} | {:error, File.posix()} | :error
    def decrypt_data_file(path, master_key, wrapped_dek, opts \\ []) do
        with {:ok, envelope} <- File.read(path) do
            decrypt_data(master_key, wrapped_dek, envelope, opts)
        end
    end

    defp check_size!(value, _name, size) when is_binary(value) and byte_size(value) == size, do: :ok

    defp check_size!(value, name, size) when is_binary(value),
        do: raise(ArgumentError, "#{name} must be #{size} bytes, got #{byte_size(value)}")

    defp check_size!(value, name, _size),
        do: raise(ArgumentError, "#{name} must be a binary, got: #{inspect(value)}")

    # 16 bytes = 128 bits, the least that is still a key; Argon2 itself would
    # go down to 4.
    defp check_length!(length) when is_integer(length) and length >= @min_user_kek_length, do: :ok

    defp check_length!(length),
        do:
            raise(
                ArgumentError,
                "length must be an integer of at least #{@min_user_kek_length} bytes, got: #{inspect(length)}"
            )

    defp normalize(password, false), do: password

    defp normalize(password, true) do
        if String.valid?(password), do: :unicode.characters_to_nfc_binary(password), else: password
    end

    defp check_binary!(value, _name, min_length)
         when is_binary(value) and byte_size(value) >= min_length,
         do: :ok

    defp check_binary!(value, name, min_length) when is_binary(value),
        do:
            raise(
                ArgumentError,
                "#{name} must be at least #{min_length} bytes, got #{byte_size(value)}"
            )

    defp check_binary!(value, name, _min_length),
        do: raise(ArgumentError, "#{name} must be a binary, got: #{inspect(value)}")
end
