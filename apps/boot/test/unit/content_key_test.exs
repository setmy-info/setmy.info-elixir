defmodule SetmyInfo.Boot.ContentKeyTest do
    use ExUnit.Case, async: false

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.ContentKey
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig
    alias SetmyInfo.Cryptography

    @app :boot_content_key_test

    setup do
        master_key = Cryptography.random_bytes(32)
        dek = Cryptography.random_bytes(32)
        wrapped_dek = Cryptography.aes_256_gcm_encrypt(master_key, dek, "dek_sys_v1")
        envelope = Cryptography.aes_256_gcm_encrypt(dek, "hello", "data_v1")

        on_exit(fn ->
            ContentKey.clear()
            ContentKey.clear(:invoices)
        end)

        %{
            master_key: Base.encode64(master_key),
            wrapped_dek: Base.encode64(wrapped_dek),
            envelope: envelope
        }
    end

    defp configure(content) do
        Configuration.put(@app, %ApplicationConfig{
            merged_configuration: %{"smi" => content},
            profiles_list: []
        })
    end

    defp content(keys), do: %{"masterKey" => keys.master_key, "wrappedDek" => keys.wrapped_dek}

    test "loads the keys of the configuration and decrypts", keys do
        configure(%{"content" => content(keys)})

        assert ContentKey.load!(@app) == :ok
        assert ContentKey.loaded?()
        assert ContentKey.health() == :ok
        assert ContentKey.decrypt(keys.envelope) == {:ok, "hello"}
        assert ContentKey.decrypt("damaged" <> keys.envelope) == {:error, :not_decrypted}
    end

    test "both keys empty is not configured" do
        configure(%{"content" => %{"masterKey" => "", "wrappedDek" => ""}})

        assert ContentKey.load!(@app) == :not_configured
        refute ContentKey.loaded?()
        assert ContentKey.health() == :error
        assert ContentKey.decrypt("anything") == {:error, :no_key}
    end

    test "a missing, invalid or wrong key fails without its value", keys do
        assert_raise ArgumentError, ~r/smi.content.masterKey is not configured/, fn ->
            ContentKey.load_keys!("", keys.wrapped_dek)
        end

        assert_raise ArgumentError, ~r/not base64/, fn ->
            ContentKey.load_keys!("not base64!", keys.wrapped_dek)
        end

        assert_raise ArgumentError, ~r/32 bytes/, fn ->
            ContentKey.load_keys!(Base.encode64("short"), keys.wrapped_dek)
        end

        other = Base.encode64(Cryptography.random_bytes(32))
        error = assert_raise ArgumentError, fn -> ContentKey.load_keys!(other, keys.wrapped_dek) end
        assert error.message =~ "cannot be unwrapped"
        refute error.message =~ other
    end

    test "a named key set under its own path", keys do
        configure(%{"invoices" => content(keys)})

        assert ContentKey.load!(@app, name: :invoices, path: "smi.invoices") == :ok
        assert ContentKey.decrypt(keys.envelope, name: :invoices) == {:ok, "hello"}
        assert ContentKey.decrypt(keys.envelope) == {:error, :no_key}
    end
end
