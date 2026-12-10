defmodule SetmyInfo.Cryptography.SigningFileTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography.Signing

    @moduletag :integration
    @moduletag :tmp_dir

    defp mode(path), do: File.stat!(path).mode |> Bitwise.band(0o777)

    test "generate_key_pair_files/2 writes the raw keys, the private one 0600", %{tmp_dir: dir} do
        private_path = Path.join(dir, "jwt.priv.bin")
        public_path = Path.join(dir, "jwt.pub.bin")

        assert Signing.generate_key_pair_files(private_path, public_path) ==
                 {:ok, {private_path, public_path}}

        assert mode(private_path) == 0o600
        assert mode(public_path) == 0o644
        assert Signing.public_key(File.read!(private_path)) == File.read!(public_path)
    end

    test "existing files are never overwritten, nothing is written then", %{tmp_dir: dir} do
        private_path = Path.join(dir, "jwt.priv.bin")
        public_path = Path.join(dir, "jwt.pub.bin")
        File.write!(public_path, "keep")

        assert Signing.generate_key_pair_files(private_path, public_path) == {:error, :eexist}
        refute File.exists?(private_path)
        assert File.read!(public_path) == "keep"

        File.write!(private_path, "keep")
        File.rm!(public_path)
        assert {:error, :eexist} = Signing.generate_key_pair_files(private_path, public_path)
        assert File.read!(private_path) == "keep"
        refute File.exists?(public_path)
    end
end
