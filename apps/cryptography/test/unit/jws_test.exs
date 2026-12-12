defmodule SetmyInfo.Cryptography.JwsTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography.Jws
    alias SetmyInfo.Cryptography.Signing

    @input "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJ0ZXN0In0"

    setup_all do
        rsa = :public_key.generate_key({:rsa, 2048, 65_537})
        rsa_public = {:RSAPublicKey, elem(rsa, 2), elem(rsa, 3)}

        ec =
            for {size, curve} <- [{"256", :secp256r1}, {"384", :secp384r1}, {"512", :secp521r1}],
                into: %{} do
                private = :public_key.generate_key({:namedCurve, curve})
                {size, {private, ec_public(private)}}
            end

        {ed_private, ed_public} = Signing.generate_key_pair()

        %{rsa: {rsa, rsa_public}, ec: ec, ed: {ed_private, ed_public}}
    end

    defp ec_public({:ECPrivateKey, _version, _private, parameters, public, _attributes}),
        do: {{:ECPoint, public}, parameters}

    defp ec_public({:ECPrivateKey, _version, _private, parameters, public}),
        do: {{:ECPoint, public}, parameters}

    defp pem(type, key), do: :public_key.pem_encode([:public_key.pem_entry_encode(type, key)])

    defp der(type, key) do
        {_type, der, _encryption} = :public_key.pem_entry_encode(type, key)
        der
    end

    test "every algorithm signs and verifies, and refuses a changed input", keys do
        {rsa, rsa_public} = keys.rsa
        {ed_private, ed_public} = keys.ed

        pairs =
            [
                {"HS256", String.duplicate("k", 32), String.duplicate("k", 32)},
                {"HS384", String.duplicate("k", 48), String.duplicate("k", 48)},
                {"HS512", String.duplicate("k", 64), String.duplicate("k", 64)},
                {"RS256", rsa, rsa_public},
                {"RS384", rsa, rsa_public},
                {"RS512", rsa, rsa_public},
                {"EdDSA", ed_private, ed_public}
            ] ++
                for {size, {private, public}} <- keys.ec, do: {"ES" <> size, private, public}

        assert Enum.map(pairs, &elem(&1, 0)) |> Enum.sort() == Enum.sort(Jws.algorithms())

        for {algorithm, private, public} <- pairs do
            signature = Jws.sign(algorithm, @input, private)
            assert Jws.verify(algorithm, @input, signature, public), algorithm
            refute Jws.verify(algorithm, @input <> "x", signature, public), algorithm
        end
    end

    test "HMAC is RFC 7518's: the same bytes as :crypto.mac" do
        secret = String.duplicate("s", 32)
        assert Jws.sign("HS256", @input, secret) == :crypto.mac(:hmac, :sha256, secret, @input)
    end

    test "ES signatures are r and s of the curve size, not DER", keys do
        for {size, bytes} <- [{"256", 64}, {"384", 96}, {"512", 132}] do
            {private, public} = keys.ec[size]
            signature = Jws.sign("ES" <> size, @input, private)
            assert byte_size(signature) == bytes
            refute Jws.verify("ES" <> size, @input, binary_part(signature, 0, bytes - 1), public)
        end
    end

    test "a key of the wrong kind or size is refused", keys do
        {rsa, rsa_public} = keys.rsa
        {p256, p256_public} = keys.ec["256"]

        assert {:error, "HS256 needs a secret of at least 32 bytes"} =
                 Jws.check_key("HS256", "short", :private)

        assert {:error, _message} = Jws.check_key("HS512", String.duplicate("k", 63), :public)

        assert {:error, "RS256 needs an RSA private key"} =
                 Jws.check_key("RS256", rsa_public, :private)

        assert {:error, "ES384 needs an EC public key on secp384r1"} =
                 Jws.check_key("ES384", p256_public, :public)

        assert {:error, _message} = Jws.check_key("ES256", rsa, :private)
        assert {:error, _message} = Jws.check_key("EdDSA", p256, :private)
        assert {:error, ~s(algorithm "none" is not supported)} = Jws.check_key("none", "x", :public)

        small = :public_key.generate_key({:rsa, 1024, 65_537})

        assert {:error, "RS256 needs an RSA key of at least 2048 bits"} =
                 Jws.check_key("RS256", small, :private)

        assert_raise ArgumentError, fn -> Jws.sign("HS256", @input, "short") end
    end

    test "keys are read from PEM and DER, RSA, EC and Ed25519", keys do
        {rsa, rsa_public} = keys.rsa
        {p384, p384_public} = keys.ec["384"]
        {ed_private, ed_public} = keys.ed

        assert Jws.decode_private_key(pem(:PrivateKeyInfo, rsa)) == {:ok, rsa}
        assert Jws.decode_private_key(pem(:RSAPrivateKey, rsa)) == {:ok, rsa}
        assert Jws.decode_private_key(der(:PrivateKeyInfo, rsa)) == {:ok, rsa}
        assert Jws.decode_public_key(pem(:SubjectPublicKeyInfo, rsa_public)) == {:ok, rsa_public}
        assert Jws.decode_public_key(der(:SubjectPublicKeyInfo, rsa_public)) == {:ok, rsa_public}

        assert {:ok, decoded} = Jws.decode_private_key(pem(:ECPrivateKey, p384))
        assert Jws.verify("ES384", @input, Jws.sign("ES384", @input, decoded), p384_public)
        assert {:ok, decoded_public} = Jws.decode_public_key(pem(:SubjectPublicKeyInfo, p384_public))
        assert Jws.verify("ES384", @input, Jws.sign("ES384", @input, p384), decoded_public)

        assert Jws.decode_private_key(ed_private) == {:ok, ed_private}
        assert Jws.decode_private_key(Signing.private_key_to_pem(ed_private)) == {:ok, ed_private}
        assert Jws.decode_public_key(Signing.public_key_to_pem(ed_public)) == {:ok, ed_public}

        assert Jws.decode_private_key("not a key") == :error
        assert Jws.decode_public_key("not a key") == :error
        assert Jws.decode_private_key("-----BEGIN NOTHING-----") == :error
    end
end
