defmodule SetmyInfo.Jwt.KeyFilesTest do
    @moduledoc """
    Integration tier: services that read their keys from files, as
    java-jwt-models' RSA service reads src/test/resources/rsa (generate.sh:
    priv.key.pem, its DER PKCS #8 priv.key.der, pub.key.pem). The files are
    written per test into its own temporary directory.
    """
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Cryptography.Signing
    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.Service
    alias SetmyInfo.Jwt.ServiceError

    @moduletag :integration
    @moduletag :tmp_dir

    defp write(dir, name, content) do
        path = Path.join(dir, name)
        File.write!(path, content)
        path
    end

    defp pem(type, key), do: :public_key.pem_encode([:public_key.pem_entry_encode(type, key)])

    defp der(type, key) do
        {_type, der, _encryption} = :public_key.pem_entry_encode(type, key)
        der
    end

    defp round_trip(name) do
        token_string = name |> ExtendedToken.new() |> Data.make_fully_populated_token() |> to_string()
        parsed = Jwt.parse!(ExtendedToken.new(name), token_string)
        assert parsed.user_id == "#12345"
        assert Jwt.claim_as_date(parsed, "dateClaim") == @moment
    end

    defp unique(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"

    defp service(name, algorithm, private_file, public_file) do
        Service.init!(
            Service.new(
                service_name: name,
                issuer: @issuer,
                private_key_file_name: private_file,
                public_key_file_name: public_file,
                algorithm_name: algorithm,
                expiration_minutes: @example_session_minutes
            )
        )
    end

    test "RS256 from priv.key.der and pub.key.pem, as java-jwt-models", %{tmp_dir: dir} do
        {private, public} = Data.rsa_keys()
        private_file = write(dir, "priv.key.der", der(:PrivateKeyInfo, private))
        public_file = write(dir, "pub.key.pem", pem(:SubjectPublicKeyInfo, public))

        service = service(unique("RSA_FILES"), "RS256", private_file, public_file)

        assert service.private_key == private
        assert service.public_key == public
        round_trip(service.service_name)
    end

    test "RS512 from PEM files, PKCS #8 and PKCS #1", %{tmp_dir: dir} do
        {private, public} = Data.rsa_keys()

        for {type, index} <- [{:PrivateKeyInfo, 1}, {:RSAPrivateKey, 2}] do
            private_file = write(dir, "priv#{index}.key.pem", pem(type, private))
            public_file = write(dir, "pub#{index}.key.pem", pem(:SubjectPublicKeyInfo, public))

            round_trip(
                service(unique("RSA_PEM_#{index}"), "RS512", private_file, public_file).service_name
            )
        end
    end

    test "ES384 from PEM files", %{tmp_dir: dir} do
        private = :public_key.generate_key({:namedCurve, :secp384r1})
        public = {{:ECPoint, elem(private, 4)}, elem(private, 3)}
        private_file = write(dir, "ec.key.pem", pem(:ECPrivateKey, private))
        public_file = write(dir, "ec.pub.pem", pem(:SubjectPublicKeyInfo, public))

        round_trip(service(unique("EC_FILES"), "ES384", private_file, public_file).service_name)
    end

    test "EdDSA from smi-pki-generate-signing-keys' raw .bin files, and from their PEM", %{
        tmp_dir: dir
    } do
        private_file = Path.join(dir, "jwt.priv.bin")
        public_file = Path.join(dir, "jwt.pub.bin")
        {:ok, _files} = Signing.generate_key_pair_files(private_file, public_file)
        round_trip(service(unique("ED_BIN"), "EdDSA", private_file, public_file).service_name)

        private_pem = write(dir, "jwt.priv.pem", Signing.private_key_to_pem(File.read!(private_file)))
        public_pem = write(dir, "jwt.pub.pem", Signing.public_key_to_pem(File.read!(public_file)))
        round_trip(service(unique("ED_PEM"), "EdDSA", private_pem, public_pem).service_name)
    end

    test "a verifier with the public key file only parses the signer's tokens", %{tmp_dir: dir} do
        {private, public} = Data.rsa_keys()
        private_file = write(dir, "priv.key.der", der(:PrivateKeyInfo, private))
        public_file = write(dir, "pub.key.pem", pem(:SubjectPublicKeyInfo, public))
        signer = service(unique("SIGNER_FILE"), "RS256", private_file, nil)
        verifier = service(unique("VERIFIER_FILE"), "RS256", nil, public_file)

        token_string = signer.service_name |> ExtendedToken.new() |> Jwt.put_defaults() |> to_string()
        assert {:ok, _token} = Jwt.parse(ExtendedToken.new(verifier.service_name), token_string)
    end

    test "a missing or unreadable key file is a ServiceError naming it", %{tmp_dir: dir} do
        missing = Path.join(dir, "missing.pem")

        assert_raise ServiceError, ~r/Can't read key file ".*missing.pem": enoent/, fn ->
            service(unique("MISSING"), "RS256", missing, nil)
        end

        garbage = write(dir, "garbage.pem", "not a key")

        assert_raise ServiceError, ~r/Can't decode key file ".*garbage.pem"/, fn ->
            service(unique("GARBAGE"), "RS256", garbage, nil)
        end
    end
end
