defmodule SetmyInfo.Commons.File.OperationsTest do
    @moduledoc """
    Integration tier (ADR-0031: touches the file system): creating files.
    Every test writes into its own temporary directory.
    """

    use ExUnit.Case, async: true

    alias SetmyInfo.Commons.File.Operations

    @moduletag :integration
    @moduletag :tmp_dir

    defp mode(path), do: File.stat!(path).mode |> Bitwise.band(0o777)

    describe "create_file/3" do
        test "saves the data as it is", %{tmp_dir: dir} do
            path = Path.join(dir, "data.bin")
            data = :crypto.strong_rand_bytes(32)

            assert {:ok, ^path} = Operations.create_file(path, data)
            assert File.read!(path) == data
        end

        test "takes iodata", %{tmp_dir: dir} do
            path = Path.join(dir, "parts.txt")
            assert {:ok, ^path} = Operations.create_file(path, ["ab", ?c, ["d"]])
            assert File.read!(path) == "abcd"
        end

        test "mode: sets the permissions", %{tmp_dir: dir} do
            secret = Path.join(dir, "secret.bin")
            shared = Path.join(dir, "shared.txt")

            assert {:ok, _} = Operations.create_file(secret, "key", mode: 0o600)
            assert {:ok, _} = Operations.create_file(shared, "text", mode: 0o644)

            assert mode(secret) == 0o600
            assert mode(shared) == 0o644
        end

        test "never overwrites an existing file by default", %{tmp_dir: dir} do
            path = Path.join(dir, "data.txt")
            {:ok, _} = Operations.create_file(path, "first")

            assert {:error, :eexist} = Operations.create_file(path, "second")
            assert File.read!(path) == "first"
        end

        test "overwrite: true replaces an existing file", %{tmp_dir: dir} do
            path = Path.join(dir, "data.txt")
            {:ok, _} = Operations.create_file(path, "a longer first")

            assert {:ok, ^path} = Operations.create_file(path, "second", overwrite: true)
            assert File.read!(path) == "second"
        end

        test "a missing directory is an error, not created on the fly", %{tmp_dir: dir} do
            path = Path.join([dir, "no-such-dir", "data.txt"])

            assert {:error, :enoent} = Operations.create_file(path, "data")
            refute File.exists?(Path.dirname(path))
        end

        test "remove_partial: a failed write removes the file, unless false", %{tmp_dir: dir} do
            removed = Path.join(dir, "removed.bin")
            kept = Path.join(dir, "kept.bin")
            # Not iodata: the write raises after the file was created.
            bad = [:not_iodata]

            assert_raise ArgumentError, fn -> Operations.create_file(removed, bad) end
            refute File.exists?(removed)

            assert_raise ArgumentError, fn ->
                Operations.create_file(kept, bad, remove_partial: false)
            end

            assert File.exists?(kept)
        end

        test "an unknown option raises before a file is created", %{tmp_dir: dir} do
            path = Path.join(dir, "data.txt")
            assert_raise ArgumentError, fn -> Operations.create_file(path, "data", perms: 0o600) end
            refute File.exists?(path)
        end
    end
end
