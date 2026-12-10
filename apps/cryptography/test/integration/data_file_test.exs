defmodule SetmyInfo.Cryptography.DataFileTest do
    @moduledoc """
    Integration tier (ADR-0031: touches the file system): decrypting a data
    file written as `smi-pki-data-encrypt` writes it. Every test writes into
    its own temporary directory (`@tag :tmp_dir`).
    """

    use ExUnit.Case, async: true

    alias SetmyInfo.Commons.String.Operations, as: StringOperations
    alias SetmyInfo.Cryptography

    @moduletag :integration
    @moduletag :tmp_dir

    setup %{tmp_dir: dir} do
        master_key = Cryptography.random_bytes(32)
        dek = Cryptography.random_bytes(32)
        wrapped_dek = Cryptography.aes_256_gcm_encrypt(master_key, dek, "dek_sys_v1")

        write = fn name, content ->
            path = Path.join(dir, name)
            File.write!(path, Cryptography.aes_256_gcm_encrypt(dek, content, "data_v1"))
            path
        end

        %{master_key: master_key, wrapped_dek: wrapped_dek, write: write, dir: dir}
    end

    test "returns the text content, which binary_to_text accepts",
         %{master_key: key, wrapped_dek: wrapped, write: write} do
        path = write.("hello.txt.enc", "Hello World!\n")

        assert {:ok, content} = Cryptography.decrypt_data_file(path, key, wrapped)
        assert {:ok, "Hello World!\n"} = StringOperations.binary_to_text(content)
    end

    test "returns binary content as it is, binary_to_text refuses it",
         %{master_key: key, wrapped_dek: wrapped, write: write} do
        bytes = <<0xFF, 0xD8, 0xFF, 0xE0, 0, 16>>
        path = write.("image.jpg.enc", bytes)

        assert {:ok, ^bytes} = Cryptography.decrypt_data_file(path, key, wrapped)
        assert :error = StringOperations.binary_to_text(bytes)
    end

    test "returns the File.read error for a missing file", %{
        master_key: key,
        wrapped_dek: wrapped,
        dir: dir
    } do
        assert {:error, :enoent} =
                 Cryptography.decrypt_data_file(Path.join(dir, "missing.enc"), key, wrapped)
    end

    test "returns :error for a wrong master key or a file that is not an envelope",
         %{master_key: key, wrapped_dek: wrapped, write: write, dir: dir} do
        path = write.("hello.txt.enc", "Hello")
        plain = Path.join(dir, "plain.txt")
        File.write!(plain, "not encrypted")

        assert :error = Cryptography.decrypt_data_file(path, Cryptography.random_bytes(32), wrapped)
        assert :error = Cryptography.decrypt_data_file(plain, key, wrapped)
    end
end
