defmodule SetmyInfo.Boot.ContentKey do
    @moduledoc """
    The data key (DEK) of a service's encrypted content, unwrapped once at
    start and kept in memory only (`:persistent_term`), never written
    anywhere.

    The key hierarchy of the SMI tools (`smi-pki-data-encrypt`,
    `smi-pki-data-encrypt-dir`; `SetmyInfo.Cryptography`): the system master
    key wraps the DEK (`wrapped_dek_sys.bin`, AES-256-GCM, AAD `dek_sys_v1`),
    and the DEK encrypts every `*.enc` file (AES-256-GCM, AAD `data_v1`).

    Both keys are configuration and come as BASE64 values, never as files.
    In Docker and Kubernetes they are environment variables (`base64 -w0 <file>`), so
    nothing is mounted. A service declares the keys, empty, in its `application.yaml`,
    which makes them overridable from the environment:

        smi:
            content:
                masterKey: ""      # SMI_CONTENT_MASTER_KEY
                wrappedDek: ""     # SMI_CONTENT_WRAPPED_DEK

    and loads them at start, before its endpoint:

        :ok | :not_configured = ContentKey.load!(:my_service)

    After that `decrypt/2` opens the envelopes:

        {:ok, plaintext} = ContentKey.decrypt(File.read!("profile.md.enc"))

    Both keys empty is `:not_configured`: the service runs without its content.
    Anything else that is wrong fails the start with the reason: only one key given,
    not base64, a master key that is not 32 bytes, or a DEK the master key does not
    unwrap (LOCAL and LIVE keys mixed up, or a damaged value). The values themselves
    are never logged or put into an error message.

    A service with several key sets names them, each under its own
    configuration path:

        ContentKey.load!(:my_service, name: :invoices, path: "smi.invoices")
        ContentKey.decrypt(envelope, name: :invoices)

    `health/1` is an actuator check: `{SetmyInfo.Boot.ContentKey, :health, []}`.
    """

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Cryptography

    @key_length 32
    @default_path "smi.content"
    @default_dek_aad "dek_sys_v1"
    @default_data_aad "data_v1"

    @type name :: atom()

    @typedoc """
    Options of `load!/2` and `load_keys!/3`:

      * `:name` - the key set, default `:default`
      * `:path` - its configuration path (`load!/2` only), default `"smi.content"`
      * `:dek_aad` - the AAD of the wrapped DEK, default `"dek_sys_v1"`
      * `:data_aad` - the AAD of the envelopes, default `"data_v1"`
    """
    @type option ::
            {:name, name()} | {:path, String.t()} | {:dek_aad, binary()} | {:data_aad, binary()}

    @doc """
    Loads the key set of `app`'s configuration: `<path>.masterKey` and
    `<path>.wrappedDek`, base64. `:ok`, or `:not_configured` when both are
    empty. Raises `ArgumentError` with what is wrong, see the moduledoc.
    """
    @spec load!(atom(), [option()]) :: :ok | :not_configured
    def load!(app, opts \\ []) do
        path = Keyword.get(opts, :path, @default_path)
        master_key = Configuration.get(app, path <> ".masterKey", "")
        wrapped_dek = Configuration.get(app, path <> ".wrappedDek", "")
        load_keys!(master_key, wrapped_dek, opts)
    end

    @doc """
    `load!/2` of the base64 values themselves: for keys that come from
    elsewhere than the configuration. The error messages name the keys by
    `:path`.
    """
    @spec load_keys!(String.t() | nil, String.t() | nil, [option()]) :: :ok | :not_configured
    def load_keys!(master_key, wrapped_dek, opts \\ []) do
        opts =
            Keyword.validate!(opts,
                name: :default,
                path: @default_path,
                dek_aad: @default_dek_aad,
                data_aad: @default_data_aad
            )

        master_key_name = opts[:path] <> ".masterKey"
        wrapped_dek_name = opts[:path] <> ".wrappedDek"

        case {blank?(master_key), blank?(wrapped_dek)} do
            {true, true} ->
                :not_configured

            {true, false} ->
                raise ArgumentError, "#{master_key_name} is not configured, #{wrapped_dek_name} is"

            {false, true} ->
                raise ArgumentError, "#{wrapped_dek_name} is not configured, #{master_key_name} is"

            {false, false} ->
                master_key = decode!(master_key, master_key_name)
                wrapped_dek = decode!(wrapped_dek, wrapped_dek_name)
                unwrap!(master_key, wrapped_dek, opts, master_key_name, wrapped_dek_name)
        end
    end

    @doc """
    Keeps `dek` (32 bytes) as the key set `name` (default `:default`), with
    `data_aad` for its envelopes. For a DEK unwrapped elsewhere, and for tests.
    """
    @spec put(binary(), name(), binary()) :: :ok
    def put(dek, name \\ :default, data_aad \\ @default_data_aad)
        when byte_size(dek) == @key_length and is_atom(name) and is_binary(data_aad),
        do: :persistent_term.put(key(name), {dek, data_aad})

    @doc "Forgets the key set `name`."
    @spec clear(name()) :: :ok
    def clear(name \\ :default) do
        :persistent_term.erase(key(name))
        :ok
    end

    @doc "Whether the key set `name` is loaded."
    @spec loaded?(name()) :: boolean()
    def loaded?(name \\ :default), do: :persistent_term.get(key(name), nil) != nil

    @doc """
    The plaintext of an envelope of `smi-pki-data-encrypt`: `{:ok, binary}`,
    `{:error, :no_key}` when the key set is not loaded, `{:error,
    :not_decrypted}` for another key or a damaged envelope. Options:
    `:name` (default `:default`), `:data_aad` (default the key set's). For
    text, `SetmyInfo.Commons.String.Operations.binary_to_text/1` checks the
    UTF-8.
    """
    @spec decrypt(binary(), [{:name, name()} | {:data_aad, binary()}]) ::
            {:ok, binary()} | {:error, :no_key | :not_decrypted}
    def decrypt(envelope, opts \\ []) when is_binary(envelope) do
        case :persistent_term.get(key(Keyword.get(opts, :name, :default)), nil) do
            nil -> {:error, :no_key}
            {dek, data_aad} -> open(dek, envelope, Keyword.get(opts, :data_aad, data_aad))
        end
    end

    @doc "An actuator check: `:ok` when the key set `name` is loaded, `:error` otherwise."
    @spec health(name()) :: :ok | :error
    def health(name \\ :default), do: if(loaded?(name), do: :ok, else: :error)

    defp open(dek, envelope, data_aad) do
        case Cryptography.aes_256_gcm_decrypt(dek, envelope, data_aad) do
            {:ok, plaintext} -> {:ok, plaintext}
            :error -> {:error, :not_decrypted}
        end
    end

    defp unwrap!(master_key, _wrapped_dek, _opts, master_key_name, _wrapped_dek_name)
         when byte_size(master_key) != @key_length do
        raise ArgumentError,
              "#{master_key_name}: a system master key is #{@key_length} bytes, " <>
                  "got #{byte_size(master_key)}"
    end

    defp unwrap!(master_key, wrapped_dek, opts, master_key_name, wrapped_dek_name) do
        case Cryptography.unwrap_dek(master_key, wrapped_dek, opts[:dek_aad]) do
            {:ok, dek} when byte_size(dek) == @key_length ->
                put(dek, opts[:name], opts[:data_aad])

            _not_unwrapped ->
                raise ArgumentError,
                      "#{wrapped_dek_name} cannot be unwrapped with #{master_key_name} " <>
                          "(another master key - LOCAL and LIVE mixed up? - or a damaged value)"
        end
    end

    defp decode!(value, name) do
        case Base.decode64(String.trim(value), ignore: :whitespace) do
            {:ok, binary} -> binary
            :error -> raise ArgumentError, "#{name} is not base64 (base64 -w0 <file>)"
        end
    end

    defp blank?(value) when is_binary(value), do: String.trim(value) == ""
    defp blank?(nil), do: true

    defp blank?(_not_text),
        do: raise(ArgumentError, "a content key must be a base64 text")

    defp key(name), do: {__MODULE__, name}
end
