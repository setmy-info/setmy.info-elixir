defmodule SetmyInfo.Cryptography.KeyFileTest do
    @moduledoc """
    Integration tier (ADR-0031: touches the file system): generating the
    pepper, key and salt files. Every test writes into its own temporary
    directory (`@tag :tmp_dir`).
    """

    use ExUnit.Case, async: true

    alias SetmyInfo.Cryptography

    @moduletag :integration
    @moduletag :tmp_dir

    defp mode(path), do: File.stat!(path).mode |> Bitwise.band(0o777)

    describe "generate_key_file/2 - binary, the default" do
        test "writes 32 raw random bytes, readable by the owner only", %{tmp_dir: dir} do
            path = Path.join(dir, "pepper.bin")

            assert {:ok, ^path} = Cryptography.generate_key_file(path)

            assert byte_size(File.read!(path)) == 32
            assert mode(path) == 0o600
        end

        test "format: :binary is the same as the default", %{tmp_dir: dir} do
            path = Path.join(dir, "key.bin")
            assert {:ok, ^path} = Cryptography.generate_key_file(path, format: :binary)
            assert byte_size(File.read!(path)) == 32
        end

        test "length: sets the number of bytes", %{tmp_dir: dir} do
            path = Path.join(dir, "key64.bin")
            assert {:ok, ^path} = Cryptography.generate_key_file(path, length: 64)
            assert byte_size(File.read!(path)) == 64
        end

        test "two files never hold the same secret", %{tmp_dir: dir} do
            [a, b] = for name <- ["a.bin", "b.bin"], do: Path.join(dir, name)
            {:ok, _} = Cryptography.generate_key_file(a)
            {:ok, _} = Cryptography.generate_key_file(b)

            refute File.read!(a) == File.read!(b)
        end
    end

    describe "generate_key_file/2 - hex" do
        test "writes lower-case hex text without a newline, decoding back to 32 bytes", %{
            tmp_dir: dir
        } do
            path = Path.join(dir, "pepper.hex")

            assert {:ok, ^path} = Cryptography.generate_key_file(path, format: :hex)

            text = File.read!(path)
            assert byte_size(text) == 64
            assert text =~ ~r/\A[0-9a-f]{64}\z/
            assert byte_size(Base.decode16!(text, case: :lower)) == 32
            assert mode(path) == 0o600
        end

        test "with length: 64 it is 128 hex characters", %{tmp_dir: dir} do
            path = Path.join(dir, "key64.hex")
            assert {:ok, ^path} = Cryptography.generate_key_file(path, format: :hex, length: 64)
            assert File.read!(path) =~ ~r/\A[0-9a-f]{128}\z/
        end
    end

    describe "generate_pepper_file/2 and generate_salt_file/2" do
        test "generate the same kind of file", %{tmp_dir: dir} do
            pepper = Path.join(dir, "pepper.bin")
            master = Path.join(dir, "master.hex")
            salt = Path.join(dir, "salt.bin")

            assert {:ok, ^pepper} = Cryptography.generate_pepper_file(pepper)
            assert {:ok, ^master} = Cryptography.generate_key_file(master, format: :hex)
            assert {:ok, ^salt} = Cryptography.generate_salt_file(salt)

            assert byte_size(File.read!(pepper)) == 32
            assert File.read!(master) =~ ~r/\A[0-9a-f]{64}\z/
            assert byte_size(File.read!(salt)) == 32
            assert mode(salt) == 0o600
        end
    end

    describe "never overwrites, never leaves a broken file" do
        test "an existing file is refused and left untouched", %{tmp_dir: dir} do
            path = Path.join(dir, "pepper.bin")
            {:ok, _} = Cryptography.generate_pepper_file(path)
            original = File.read!(path)

            assert {:error, :eexist} = Cryptography.generate_pepper_file(path)
            assert {:error, :eexist} = Cryptography.generate_pepper_file(path, format: :hex)
            assert File.read!(path) == original
        end

        test "a missing directory is an error, not created on the fly", %{tmp_dir: dir} do
            path = Path.join([dir, "no-such-dir", "pepper.bin"])

            assert {:error, :enoent} = Cryptography.generate_pepper_file(path)
            refute File.exists?(Path.dirname(path))
        end

        test "invalid options raise before any file is created", %{tmp_dir: dir} do
            path = Path.join(dir, "pepper.bin")

            assert_raise ArgumentError, ~r/format must be :binary or :hex/, fn ->
                Cryptography.generate_key_file(path, format: :base64)
            end

            assert_raise ArgumentError, ~r/length must be/, fn ->
                Cryptography.generate_key_file(path, length: 8)
            end

            assert_raise ArgumentError, fn -> Cryptography.generate_key_file(path, size: 32) end

            refute File.exists?(path)
        end
    end
end
