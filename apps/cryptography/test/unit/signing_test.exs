defmodule SetmyInfo.Cryptography.SigningTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography.Signing

    doctest SetmyInfo.Cryptography.Signing

    # RFC 8032 section 7.1, test 1: an empty message.
    @rfc_private Base.decode16!("9D61B19DEFFD5A60BA844AF492EC2CC44449C5697B326919703BAC031CAE7F60")
    @rfc_public Base.decode16!("D75A980182B10AB7D54BFED3C964073A0EE172F3DAA62325AF021A68F707511A")
    @rfc_signature Base.decode16!(
                     "E5564300C360AC729086E2CC806E828A84877F1EB8E5D974D873E065224901555FB8821590A33BACC61E39701CF9B46BD25BF5F0595BBE24655141438E7A100B"
                   )

    test "signs and verifies as RFC 8032 says" do
        assert Signing.public_key(@rfc_private) == @rfc_public
        assert Signing.sign("", @rfc_private) == @rfc_signature
        assert Signing.verify("", @rfc_signature, @rfc_public)
        refute Signing.verify("x", @rfc_signature, @rfc_public)
        refute Signing.verify("", "short", @rfc_public)
    end

    test "a generated pair: 32 bytes each, the public key belongs to the private one" do
        {private_key, public_key} = Signing.generate_key_pair()

        assert byte_size(private_key) == 32
        assert byte_size(public_key) == 32
        assert Signing.public_key(private_key) == public_key
        assert Signing.verify("Tere", Signing.sign("Tere", private_key), public_key)

        {_other_private, other_public} = Signing.generate_key_pair()
        refute Signing.verify("Tere", Signing.sign("Tere", private_key), other_public)
    end

    test "jwt/2 is an EdDSA token whose signature verifies with the public key" do
        claims = %{"sub" => "alice", "exp" => 4_102_444_800}
        token = Signing.jwt(claims, @rfc_private)

        [header, payload, signature] = String.split(token, ".")

        assert JSON.decode!(Base.url_decode64!(header, padding: false)) == %{
                 "alg" => "EdDSA",
                 "typ" => "JWT"
               }

        assert JSON.decode!(Base.url_decode64!(payload, padding: false)) == claims

        assert Signing.verify(
                 header <> "." <> payload,
                 Base.url_decode64!(signature, padding: false),
                 @rfc_public
               )
    end

    test "PEM forms are the RFC 8410 ones OpenSSL writes" do
        assert Signing.public_key_to_pem(@rfc_public) ==
                 "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEA11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=\n-----END PUBLIC KEY-----\n"

        assert Signing.private_key_to_pem(@rfc_private) =~
                 ~r/^-----BEGIN PRIVATE KEY-----\nMC4CAQAwBQYDK2VwBCIEI/
    end

    test "decode_public_key/1 reads PEM, hex and base64 of the raw key or of its DER" do
        pem = Signing.public_key_to_pem(@rfc_public)
        der = pem |> String.split("\n") |> Enum.at(1) |> Base.decode64!()

        for text <- [
              pem,
              Base.encode16(@rfc_public),
              Base.encode16(@rfc_public, case: :lower),
              Base.encode64(@rfc_public),
              Base.url_encode64(@rfc_public, padding: false),
              Base.encode64(der),
              Base.encode16(der),
              "  " <> Base.encode64(@rfc_public) <> "\n"
            ] do
            assert Signing.decode_public_key(text) == {:ok, @rfc_public}
        end

        for text <- [
              "",
              "abc",
              Base.encode64("too short"),
              Base.encode16(:crypto.strong_rand_bytes(33))
            ],
            do: assert(Signing.decode_public_key(text) == :error)

        assert Signing.decode_public_key(nil) == :error
    end

    test "duration_seconds/1 takes every unit and refuses the rest" do
        durations = [
            {"90", 90},
            {"90s", 90},
            {"15m", 900},
            {"12h", 43_200},
            {"30d", 2_592_000},
            {"2w", 1_209_600},
            {"1y", 31_557_600}
        ]

        for {text, seconds} <- durations, do: assert(Signing.duration_seconds(text) == {:ok, seconds})

        for text <- ["", "0", "-1h", "1.5h", "h", "10x", "01h"],
            do: assert(Signing.duration_seconds(text) == :error)
    end
end
