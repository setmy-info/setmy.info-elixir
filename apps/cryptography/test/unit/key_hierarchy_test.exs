defmodule SetmyInfo.Cryptography.KeyHierarchyTest do
    @moduledoc """
    The whole envelope-encryption flow, end to end, as a worked example:

    1. system setup - one long-term pepper
    2. registration - per-user salt and DEK, USER_KEK from the password,
       DEK wrapped with USER_KEK, user data encrypted with the DEK
    3. login - USER_KEK derived again, DEK unwrapped, data decrypted
    4. failures - wrong password, wrong pepper, tampering, swapped records
    5. password change - DEK re-wrapped, data untouched

    "Stored" below means what would go into the database: salt, wrapped DEK
    and encrypted data. Never the password, the USER_KEK, the DEK or the
    pepper.
    """
    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography
    alias SetmyInfo.Cryptography.Test.Envelope

    # Cheap Argon2 for speed. Production uses the defaults (64 MiB, 3 passes).
    @kdf [t_cost: 1, m_cost: 10, parallelism: 1]

    @user_id "42"
    @password "correct horse battery staple"
    @payload ~s({"iban":"EE382200221020145685","note":"private"})

    defp dek_aad(user_id), do: "user:#{user_id}|dek|v1"
    defp data_aad(user_id), do: "user:#{user_id}|profile|v1"

    # Registration: everything returned in :stored is what the database keeps.
    defp register(user_id, password, pepper) do
        salt = Cryptography.random_bytes(16)
        dek = Cryptography.srand32()
        user_kek = Cryptography.derive_user_kek(password, salt, pepper, @kdf)

        %{
            dek: dek,
            stored: %{
                salt: salt,
                wrapped_dek: Envelope.wrap_dek(user_kek, dek, dek_aad(user_id)),
                data: Envelope.encrypt(dek, @payload, data_aad(user_id))
            }
        }
    end

    # Login: derive USER_KEK from what the user types, unwrap, decrypt.
    defp login(user_id, password, pepper, stored) do
        user_kek = Cryptography.derive_user_kek(password, stored.salt, pepper, @kdf)

        with {:ok, dek} <- Envelope.unwrap_dek(user_kek, stored.wrapped_dek, dek_aad(user_id)),
             {:ok, payload} <- Envelope.decrypt(dek, stored.data, data_aad(user_id)) do
            {:ok, dek, payload}
        end
    end

    setup do
        pepper = Cryptography.srand32()
        %{dek: dek, stored: stored} = register(@user_id, @password, pepper)
        %{pepper: pepper, dek: dek, stored: stored}
    end

    describe "generated material" do
        test "salt, pepper and DEK have the intended sizes and are all different", context do
            assert byte_size(context.stored.salt) == 16
            assert byte_size(context.pepper) == 32
            assert byte_size(context.dek) == 32
            assert Enum.uniq([context.stored.salt, context.pepper, context.dek]) |> length() == 3
        end

        test "nothing stored contains the DEK or the payload in the clear", context do
            for {_field, value} <- context.stored do
                refute :binary.match(value, context.dek) != :nomatch
                refute :binary.match(value, @payload) != :nomatch
            end
        end

        test "two users with the same password get different salts, KEKs and wrapped DEKs", context do
            other = register("43", @password, context.pepper)

            refute other.stored.salt == context.stored.salt
            refute other.stored.wrapped_dek == context.stored.wrapped_dek
        end

        test "encrypting the same payload twice gives different ciphertexts (fresh nonce)", context do
            refute Envelope.encrypt(context.dek, @payload, data_aad(@user_id)) ==
                     Envelope.encrypt(context.dek, @payload, data_aad(@user_id))
        end
    end

    describe "login with the right password" do
        test "unwraps the same DEK and decrypts the payload", context do
            assert {:ok, dek, payload} = login(@user_id, @password, context.pepper, context.stored)
            assert dek == context.dek
            assert payload == @payload
        end
    end

    describe "nothing decrypts without the right key material" do
        test "a wrong password", context do
            assert :error =
                     login(@user_id, "correct horse battery stapler", context.pepper, context.stored)
        end

        test "the right password with a wrong pepper (a stolen database alone is not enough)",
             context do
            assert :error = login(@user_id, @password, Cryptography.srand32(), context.stored)
        end

        test "data encrypted under one DEK does not open with another", context do
            assert :error =
                     Envelope.decrypt(Cryptography.srand32(), context.stored.data, data_aad(@user_id))
        end
    end

    describe "tampering is detected" do
        test "any bit flipped in the wrapped DEK - version, nonce, tag or ciphertext", context do
            user_kek =
                Cryptography.derive_user_kek(@password, context.stored.salt, context.pepper, @kdf)

            wrapped = context.stored.wrapped_dek

            for offset <- 0..(byte_size(wrapped) - 1) do
                assert :error =
                         Envelope.unwrap_dek(
                             user_kek,
                             Envelope.flip_bit(wrapped, offset),
                             dek_aad(@user_id)
                         ),
                       "bit flip at byte #{offset} was not detected"
            end
        end

        test "a bit flipped in the encrypted payload", context do
            tampered = Envelope.flip_bit(context.stored.data, byte_size(context.stored.data) - 1)
            assert :error = Envelope.decrypt(context.dek, tampered, data_aad(@user_id))
        end

        test "truncated or empty records", context do
            assert :error =
                     Envelope.decrypt(
                         context.dek,
                         binary_part(context.stored.data, 0, 20),
                         data_aad(@user_id)
                     )

            assert :error = Envelope.decrypt(context.dek, "", data_aad(@user_id))
        end

        test "a record moved to another user or field (AAD binding)", context do
            user_kek =
                Cryptography.derive_user_kek(@password, context.stored.salt, context.pepper, @kdf)

            assert :error = Envelope.unwrap_dek(user_kek, context.stored.wrapped_dek, dek_aad("43"))
            assert :error = Envelope.decrypt(context.dek, context.stored.data, data_aad("43"))
            # The wrapped DEK presented as if it were profile data:
            assert :error =
                     Envelope.unwrap_dek(user_kek, context.stored.wrapped_dek, data_aad(@user_id))
        end
    end

    describe "password change" do
        test "re-wraps the DEK only: the old password stops working, the data is untouched",
             context do
            new_password = "new password with more words"

            # Authenticate with the old password first, then wrap the same DEK anew.
            assert {:ok, dek, _payload} = login(@user_id, @password, context.pepper, context.stored)
            new_salt = Cryptography.random_bytes(16)
            new_kek = Cryptography.derive_user_kek(new_password, new_salt, context.pepper, @kdf)

            stored = %{
                context.stored
                | salt: new_salt,
                    wrapped_dek: Envelope.wrap_dek(new_kek, dek, dek_aad(@user_id))
            }

            assert stored.data == context.stored.data
            assert {:ok, ^dek, @payload} = login(@user_id, new_password, context.pepper, stored)
            assert :error = login(@user_id, @password, context.pepper, stored)
        end
    end
end
