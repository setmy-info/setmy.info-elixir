defmodule SetmyInfo.Cryptography.Test.Envelope do
    @moduledoc """
    AES-256-GCM envelope helpers for the tests: wrap a DEK with a USER_KEK,
    and encrypt payload data with the DEK. Test code, not part of the library
    (see the README section of this app for why it may move there).

    One format for both uses:

        <<version::8, nonce::binary-12, tag::binary-16, ciphertext::binary>>

    * A fresh random 96-bit nonce per encryption. GCM's security rests on a
      key never seeing the same nonce twice; random 96-bit nonces stay safe
      for about 2^32 encryptions per key.
    * `aad` (additional authenticated data) is not encrypted but is
      authenticated: decrypting with different `aad` fails. Binding the
      user id and the purpose ("user:42|dek") stops a wrapped DEK or a
      record from being swapped to another user or another field.
    * `decrypt/3` answers `:error` for every failure (wrong key, tampering,
      wrong aad, malformed input) and never says which.
    """

    @version 1
    @nonce_length 12
    @tag_length 16
    @key_length 32

    @spec encrypt(<<_::256>>, binary(), binary()) :: binary()
    def encrypt(key, plaintext, aad) when byte_size(key) == @key_length do
        nonce = :crypto.strong_rand_bytes(@nonce_length)

        {ciphertext, tag} =
            :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, plaintext, aad, @tag_length, true)

        <<@version, nonce::binary, tag::binary, ciphertext::binary>>
    end

    @spec decrypt(<<_::256>>, binary(), binary()) :: {:ok, binary()} | :error
    def decrypt(
          key,
          <<@version, nonce::binary-size(@nonce_length), tag::binary-size(@tag_length),
              ciphertext::binary>>,
          aad
        )
        when byte_size(key) == @key_length do
        case :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, ciphertext, aad, tag, false) do
            :error -> :error
            plaintext -> {:ok, plaintext}
        end
    end

    def decrypt(_key, _malformed, _aad), do: :error

    @doc "Wraps `dek` under `user_kek`, bound to `aad`."
    @spec wrap_dek(<<_::256>>, <<_::256>>, binary()) :: binary()
    def wrap_dek(user_kek, dek, aad) when byte_size(dek) == @key_length,
        do: encrypt(user_kek, dek, aad)

    @doc "Unwraps a DEK; `:error` for a wrong key, tampering or a wrong `aad`."
    @spec unwrap_dek(<<_::256>>, binary(), binary()) :: {:ok, <<_::256>>} | :error
    def unwrap_dek(user_kek, wrapped, aad) do
        case decrypt(user_kek, wrapped, aad) do
            {:ok, <<_::binary-size(@key_length)>> = dek} -> {:ok, dek}
            _other -> :error
        end
    end

    @doc "Flips one bit at `offset`: for tampering tests."
    @spec flip_bit(binary(), non_neg_integer()) :: binary()
    def flip_bit(binary, offset) do
        <<before::binary-size(^offset), byte, rest::binary>> = binary
        <<before::binary, Bitwise.bxor(byte, 1), rest::binary>>
    end
end
