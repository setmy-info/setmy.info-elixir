defmodule SetmyInfo.CryptographyTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography

    doctest SetmyInfo.Cryptography

    # Cheap Argon2 parameters (1 MiB, 1 pass) for tests about behaviour rather
    # than strength. The known-answer tests use the real defaults.
    @fast [t_cost: 1, m_cost: 10, parallelism: 1]

    @pepper "pepper-0123456789abcdefghijklmno"
    @salt "somesaltSOMESALT"

    describe "random_bytes/0,1 and the srand aliases" do
        test "return exactly the requested number of bytes" do
            for length <- [0, 1, 16, 32, 64, 1000] do
                assert byte_size(Cryptography.random_bytes(length)) == length
                assert byte_size(Cryptography.srand(length)) == length
            end
        end

        test "default to 32 bytes; srand32 and srand64 are fixed sizes" do
            assert byte_size(Cryptography.random_bytes()) == 32
            assert byte_size(Cryptography.srand()) == 32
            assert byte_size(Cryptography.srand32()) == 32
            assert byte_size(Cryptography.srand64()) == 64
        end

        test "do not repeat" do
            values = for _ <- 1..1_000, do: Cryptography.srand32()
            assert length(Enum.uniq(values)) == 1_000
        end

        test "an invalid length raises" do
            assert_raise ArgumentError, ~r/non-negative integer/, fn ->
                Cryptography.random_bytes(-1)
            end

            assert_raise ArgumentError, ~r/non-negative integer/, fn ->
                Cryptography.srand(Enum.at([1.5], 0))
            end
        end
    end

    describe "derive_user_kek/4 known answers (independent reference: the argon2 CLI)" do
        # Computed outside Elixir: HMAC-SHA256(pepper, NFC(password)) in Python,
        # piped into the reference `argon2` CLI as
        #   argon2 somesaltSOMESALT -id -t 3 -k 65536 -p 4 -l 32 -r
        # These pin the whole derivation, defaults included. If one fails, every
        # USER_KEK in production would change: do not "fix" the expected value.
        test "ASCII password with the default parameters" do
            assert Cryptography.derive_user_kek("correct horse battery staple", @salt, @pepper)
                   |> Base.encode16(case: :lower) ==
                       "dcff54ae35fd2e7f252dee13c722318b1f659726d71eea47354c5420515ccbdc"
        end

        test "length: 64 (argon2 ... -l 64)" do
            assert Cryptography.derive_user_kek("correct horse battery staple", @salt, @pepper,
                     length: 64
                   )
                   |> Base.encode16(case: :lower) ==
                       "0193a601c8494a1a805e9fbc72d4fa9840552cf8818da95b8cbf62a8387edce0" <>
                           "2285aad3314361ab950486277f5e8e9550fbc97001789130ce0a9b0d47d24add"
        end

        test "non-ASCII password, normalized to NFC first" do
            assert Cryptography.derive_user_kek("pässwörd", @salt, @pepper)
                   |> Base.encode16(case: :lower) ==
                       "f92c3229b00034f6c45e55c1c0960aaca1cc9ee9625a8d1fcf89a7128731c894"
        end
    end

    describe "derive_user_kek/4 behaviour" do
        test "returns 32 raw bytes, not hex or Base64 text" do
            kek = Cryptography.derive_user_kek("secret", @salt, @pepper, @fast)

            assert byte_size(kek) == 32
            # 32 bytes of hex text would be 64 bytes long, and match this:
            refute kek =~ ~r/\A[0-9a-f]{64}\z/
            assert Base.decode16(Base.encode16(kek)) == {:ok, kek}
        end

        test "length: sets the size; the default is 32" do
            for length <- [16, 24, 32, 48, 64, 128] do
                kek =
                    Cryptography.derive_user_kek(
                        "secret",
                        @salt,
                        @pepper,
                        Keyword.put(@fast, :length, length)
                    )

                assert byte_size(kek) == length
            end

            assert Cryptography.derive_user_kek("secret", @salt, @pepper, @fast) ==
                     Cryptography.derive_user_kek(
                         "secret",
                         @salt,
                         @pepper,
                         Keyword.put(@fast, :length, 32)
                     )
        end

        test "a longer key is a different key, not an extension of the shorter one" do
            short = Cryptography.derive_user_kek("secret", @salt, @pepper, @fast)

            long =
                Cryptography.derive_user_kek("secret", @salt, @pepper, Keyword.put(@fast, :length, 64))

            refute binary_part(long, 0, 32) == short
        end

        test "is 32 bytes and deterministic for the same inputs" do
            kek = Cryptography.derive_user_kek("secret", @salt, @pepper, @fast)

            assert byte_size(kek) == 32
            assert Cryptography.derive_user_kek("secret", @salt, @pepper, @fast) == kek
            assert Cryptography.user_kek("secret", @salt, @pepper, @fast) == kek
        end

        test "changes with each input" do
            kek = Cryptography.derive_user_kek("secret", @salt, @pepper, @fast)

            refute Cryptography.derive_user_kek("secreT", @salt, @pepper, @fast) == kek
            refute Cryptography.derive_user_kek("secret", "somesaltSOMESALt", @pepper, @fast) == kek

            refute Cryptography.derive_user_kek(
                     "secret",
                     @salt,
                     "pepper-0123456789abcdefghijklmnO",
                     @fast
                   ) == kek
        end

        test "changes with each Argon2 parameter" do
            kek = Cryptography.derive_user_kek("secret", @salt, @pepper, @fast)

            refute Cryptography.derive_user_kek(
                     "secret",
                     @salt,
                     @pepper,
                     Keyword.put(@fast, :t_cost, 2)
                   ) == kek

            refute Cryptography.derive_user_kek(
                     "secret",
                     @salt,
                     @pepper,
                     Keyword.put(@fast, :m_cost, 11)
                   ) == kek

            refute Cryptography.derive_user_kek(
                     "secret",
                     @salt,
                     @pepper,
                     Keyword.put(@fast, :parallelism, 2)
                   ) == kek
        end

        test "password and pepper cannot trade bytes (HMAC, not concatenation)" do
            # With password <> pepper both pairs would be the same bytes: "abc" <> x.
            x = String.duplicate("x", 32)
            assert "ab" <> "c" <> x == "abc" <> x

            refute Cryptography.derive_user_kek("ab", @salt, "c" <> x, @fast) ==
                     Cryptography.derive_user_kek("abc", @salt, x, @fast)
        end

        test "composed and decomposed Unicode give the same key, unless normalize: false" do
            composed = "pässword"
            decomposed = "pässword"
            refute composed == decomposed

            assert Cryptography.derive_user_kek(composed, @salt, @pepper, @fast) ==
                     Cryptography.derive_user_kek(decomposed, @salt, @pepper, @fast)

            raw = Keyword.put(@fast, :normalize, false)

            refute Cryptography.derive_user_kek(composed, @salt, @pepper, raw) ==
                     Cryptography.derive_user_kek(decomposed, @salt, @pepper, raw)
        end

        test "arbitrary bytes work as password, salt and pepper (non-UTF-8, NUL bytes)" do
            password = <<0, 255, 0, 128, 10>>
            salt = <<0::128>>
            pepper = <<255, 0>> <> Cryptography.srand(30)

            kek = Cryptography.derive_user_kek(password, salt, pepper, @fast)
            assert kek == Cryptography.derive_user_kek(password, salt, pepper, @fast)
            refute kek == Cryptography.derive_user_kek(<<0, 255, 0, 128, 11>>, salt, pepper, @fast)
        end

        test "a 64-byte pepper (srand64) works" do
            assert byte_size(
                     Cryptography.derive_user_kek("secret", @salt, Cryptography.srand64(), @fast)
                   ) == 32
        end
    end

    describe "derive_user_kek/4 input validation" do
        test "non-binary inputs raise" do
            assert_raise ArgumentError, ~r/password must be a binary/, fn ->
                Cryptography.derive_user_kek(Enum.at([~c"secret"], 0), @salt, @pepper, @fast)
            end

            assert_raise ArgumentError, ~r/salt must be a binary/, fn ->
                Cryptography.derive_user_kek("secret", Enum.at([nil], 0), @pepper, @fast)
            end
        end

        test "an empty password, a short salt or a short pepper raise" do
            assert_raise ArgumentError, ~r/password must be at least 1 bytes/, fn ->
                Cryptography.derive_user_kek("", @salt, @pepper, @fast)
            end

            assert_raise ArgumentError, ~r/salt must be at least 16 bytes, got 15/, fn ->
                Cryptography.derive_user_kek("secret", "somesaltSOMESAL", @pepper, @fast)
            end

            assert_raise ArgumentError, ~r/pepper must be at least 32 bytes, got 31/, fn ->
                Cryptography.derive_user_kek("secret", @salt, String.duplicate("p", 31), @fast)
            end
        end

        test "a length below 16 or not an integer raises" do
            for length <- [15, 0, -1, 32.0, "32"] do
                assert_raise ArgumentError, ~r/length must be an integer of at least 16 bytes/, fn ->
                    Cryptography.derive_user_kek(
                        "secret",
                        @salt,
                        @pepper,
                        Keyword.put(@fast, :length, length)
                    )
                end
            end
        end

        test "an unknown option raises" do
            assert_raise ArgumentError, ~r/unknown keys \[:memory\]/, fn ->
                Cryptography.derive_user_kek("secret", @salt, @pepper, memory: 1)
            end
        end
    end

    describe "password_hmac/3 and argon2id_kdf/3 - the steps of derive_user_kek/4" do
        test "password_hmac is HMAC-SHA256(pepper, password) (independent reference: Python hmac)" do
            assert Cryptography.password_hmac("correct horse battery staple", @pepper)
                   |> Base.encode16(case: :lower) ==
                       "383724c00fe128972de9ee06ddc180c58db404df5d4b825fa7bb31198325aa53"
        end

        test "the two steps give the derive_user_kek known answer" do
            assert "correct horse battery staple"
                   |> Cryptography.password_hmac(@pepper)
                   |> Cryptography.argon2id_kdf(@salt)
                   |> Base.encode16(case: :lower) ==
                       "dcff54ae35fd2e7f252dee13c722318b1f659726d71eea47354c5420515ccbdc"
        end

        test "options go to the step they belong to" do
            composed = "e\u0301"
            nfc = "\u00e9"

            assert Cryptography.password_hmac(composed, @pepper) ==
                     Cryptography.password_hmac(nfc, @pepper)

            refute Cryptography.password_hmac(composed, @pepper, normalize: false) ==
                     Cryptography.password_hmac(nfc, @pepper)

            assert "secret"
                   |> Cryptography.password_hmac(@pepper, normalize: false)
                   |> Cryptography.argon2id_kdf(@salt, [length: 64] ++ @fast) ==
                       Cryptography.derive_user_kek(
                           "secret",
                           @salt,
                           @pepper,
                           [length: 64, normalize: false] ++ @fast
                       )
        end

        test "invalid input raises" do
            assert_raise ArgumentError, ~r/password/, fn -> Cryptography.password_hmac("", @pepper) end
            assert_raise ArgumentError, ~r/pepper/, fn -> Cryptography.password_hmac("pw", "short") end

            assert_raise ArgumentError, ~r/secret/, fn ->
                Cryptography.argon2id_kdf("", @salt, @fast)
            end

            assert_raise ArgumentError, ~r/salt/, fn ->
                Cryptography.argon2id_kdf("s", "short", @fast)
            end

            assert_raise ArgumentError, ~r/length/, fn ->
                Cryptography.argon2id_kdf("s", @salt, [length: 8] ++ @fast)
            end

            assert_raise ArgumentError, fn ->
                Cryptography.argon2id_kdf("s", @salt, normalize: true)
            end
        end
    end

    describe "aes_256_gcm_encrypt_with_nonce/4 known answers (GCM spec test cases 13 and 14)" do
        # McGrew & Viega, "The Galois/Counter Mode of Operation", AES-256 with a
        # zero key and a zero nonce. The envelope is version, nonce, tag, ciphertext.
        @zero_key <<0::256>>
        @zero_nonce <<0::96>>

        test "empty plaintext (test case 13)" do
            assert <<1, @zero_nonce::binary, tag::binary-16>> =
                     Cryptography.aes_256_gcm_encrypt_with_nonce(@zero_key, @zero_nonce, "")

            assert Base.encode16(tag, case: :lower) == "530f8afbc74536b9a963b4f1c4cb738b"
        end

        test "16 zero bytes (test case 14)" do
            assert <<1, @zero_nonce::binary, tag::binary-16, ciphertext::binary>> =
                     Cryptography.aes_256_gcm_encrypt_with_nonce(@zero_key, @zero_nonce, <<0::128>>)

            assert Base.encode16(ciphertext, case: :lower) == "cea7403d4d606b6e074ec5d3baf39d18"
            assert Base.encode16(tag, case: :lower) == "d0d1c8a799996bf0265b98b5d48ab919"
        end
    end

    describe "aes_256_gcm_encrypt/3 and aes_256_gcm_decrypt/3" do
        test "round trip, with and without aad" do
            key = Cryptography.srand32()

            assert {:ok, "data"} =
                     key
                     |> Cryptography.aes_256_gcm_encrypt("data")
                     |> then(&Cryptography.aes_256_gcm_decrypt(key, &1))

            envelope = Cryptography.aes_256_gcm_encrypt(key, "data", "dek_user_v1")
            assert {:ok, "data"} = Cryptography.aes_256_gcm_decrypt(key, envelope, "dek_user_v1")
        end

        test "is aes_256_gcm_encrypt_with_nonce/4 with a fresh nonce each time" do
            key = Cryptography.srand32()

            <<1, nonce::binary-12, _rest::binary>> =
                envelope = Cryptography.aes_256_gcm_encrypt(key, "data", "aad")

            assert envelope == Cryptography.aes_256_gcm_encrypt_with_nonce(key, nonce, "data", "aad")
            refute envelope == Cryptography.aes_256_gcm_encrypt(key, "data", "aad")
        end

        test "every failure is :error: wrong key, wrong aad, tampering, malformed" do
            key = Cryptography.srand32()
            envelope = Cryptography.aes_256_gcm_encrypt(key, "data", "aad")
            head_size = byte_size(envelope) - 1
            <<head::binary-size(^head_size), last>> = envelope

            assert :error = Cryptography.aes_256_gcm_decrypt(Cryptography.srand32(), envelope, "aad")
            assert :error = Cryptography.aes_256_gcm_decrypt(key, envelope, "other")
            assert :error = Cryptography.aes_256_gcm_decrypt(key, envelope)

            assert :error =
                     Cryptography.aes_256_gcm_decrypt(key, head <> <<Bitwise.bxor(last, 1)>>, "aad")

            assert :error = Cryptography.aes_256_gcm_decrypt(key, head, "aad")

            assert :error =
                     Cryptography.aes_256_gcm_decrypt(key, <<2>> <> binary_part(envelope, 1, 28), "aad")

            assert :error = Cryptography.aes_256_gcm_decrypt(key, "", "aad")
        end

        test "a wrong key or nonce size, or a non-binary input, raises" do
            key = Cryptography.srand32()

            assert_raise ArgumentError, ~r/key must be 32 bytes/, fn ->
                Cryptography.aes_256_gcm_encrypt(Cryptography.random_bytes(16), "data")
            end

            assert_raise ArgumentError, ~r/nonce must be 12 bytes/, fn ->
                Cryptography.aes_256_gcm_encrypt_with_nonce(key, <<0::64>>, "data")
            end

            assert_raise ArgumentError, ~r/plaintext/, fn ->
                Cryptography.aes_256_gcm_encrypt(key, :data)
            end

            assert_raise ArgumentError, ~r/key must be/, fn ->
                Cryptography.aes_256_gcm_decrypt("short", "x")
            end
        end
    end

    describe "unwrap_dek/3 and decrypt_data/4" do
        setup do
            master_key = Cryptography.random_bytes(32)
            dek = Cryptography.random_bytes(32)
            wrapped_dek = Cryptography.aes_256_gcm_encrypt(master_key, dek, "dek_sys_v1")
            %{master_key: master_key, dek: dek, wrapped_dek: wrapped_dek}
        end

        test "unwrap_dek defaults to the dek_sys_v1 AAD", %{
            master_key: key,
            dek: dek,
            wrapped_dek: wrapped
        } do
            assert {:ok, ^dek} = Cryptography.unwrap_dek(key, wrapped)
            assert {:ok, ^dek} = Cryptography.unwrap_dek(key, wrapped, "dek_sys_v1")
            assert :error = Cryptography.unwrap_dek(key, wrapped, "dek_user_v1")
            assert :error = Cryptography.unwrap_dek(Cryptography.random_bytes(32), wrapped)
        end

        test "decrypts text and binary content with the default AADs",
             %{master_key: key, dek: dek, wrapped_dek: wrapped} do
            for content <- ["Hello World!\n", <<0, 255, 1, 254>>, ""] do
                envelope = Cryptography.aes_256_gcm_encrypt(dek, content, "data_v1")
                assert {:ok, ^content} = Cryptography.decrypt_data(key, wrapped, envelope)
            end
        end

        test "takes both AADs as options", %{master_key: key, dek: dek} do
            wrapped = Cryptography.aes_256_gcm_encrypt(key, dek, "dek_v2")
            envelope = Cryptography.aes_256_gcm_encrypt(dek, "data", "data_v2")

            assert {:ok, "data"} =
                     Cryptography.decrypt_data(key, wrapped, envelope,
                         dek_aad: "dek_v2",
                         data_aad: "data_v2"
                     )

            assert :error = Cryptography.decrypt_data(key, wrapped, envelope, dek_aad: "dek_v2")
            assert :error = Cryptography.decrypt_data(key, wrapped, envelope, data_aad: "data_v2")
        end

        test "returns :error for a wrong master key, a damaged DEK or a damaged envelope",
             %{master_key: key, dek: dek, wrapped_dek: wrapped} do
            envelope = Cryptography.aes_256_gcm_encrypt(dek, "secret", "data_v1")

            flip = fn <<head::binary-size(20), byte, rest::binary>> ->
                <<head::binary, Bitwise.bxor(byte, 1), rest::binary>>
            end

            assert :error = Cryptography.decrypt_data(Cryptography.random_bytes(32), wrapped, envelope)
            assert :error = Cryptography.decrypt_data(key, flip.(wrapped), envelope)
            assert :error = Cryptography.decrypt_data(key, wrapped, flip.(envelope))
        end

        test "raises for an unknown option or a key that is not 32 bytes",
             %{master_key: key, wrapped_dek: wrapped} do
            assert_raise ArgumentError, fn -> Cryptography.decrypt_data(key, wrapped, "", aad: "x") end
            assert_raise ArgumentError, fn -> Cryptography.decrypt_data("short", wrapped, "") end
        end
    end
end
