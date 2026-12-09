defmodule SetmyInfo.Commons.File.Operations do
    @moduledoc """
    File operations. Direct port of `info.setmy.file.operations` (clj-commons)
    / `smi_python_commons.file.operations` (python-commons): a missing file is
    not an error, it yields `error_return` (default `""`), which is what makes
    "try every candidate config path, keep the ones that exist" work without
    exception handling at the call site.
    """

    @doc """
    Whole content of `file_name`, or `error_return` (default `""`) when the
    file cannot be read for any reason (missing, unreadable, a directory).
    """
    @spec read_file(Path.t(), String.t()) :: String.t()
    def read_file(file_name, error_return \\ "") do
        case File.read(file_name) do
            {:ok, content} -> content
            {:error, _reason} -> error_return
        end
    end

    @doc """
    Creates the file `path` with `data` (iodata, written as it is). Returns
    `{:ok, path}` or `{:error, reason}`; the directory must exist
    (`{:error, :enoent}`). Everything else it does is chosen with `opts`, in
    one keyword list.

        create_file("notes.txt", "text")
        create_file("/secure/kek.bin", key, mode: 0o600)
        create_file("report.txt", text, overwrite: true)

    Several options are given together in the same keyword list, in any order;
    those left out keep their default. An unknown option raises
    `ArgumentError` before any file is created:

        create_file("/secure/kek.bin", key, mode: 0o600, overwrite: true)
        create_file("/secure/kek.bin", key, mode: 0o600, overwrite: true, remove_partial: false)

    `:mode` is one integer of permission bits, in octal as for `chmod`:
    `0o600` owner read and write (secrets), `0o640` plus group read, `0o644`
    plus everyone read, `0o755` executable. Built from parts with `Bitwise`,
    `0o600 ||| 0o040` is the same `0o640`.

    Options:

    * `:overwrite` - `false` (default): only a new file, an existing one is
      `{:error, :eexist}` and left as it is; `true`: an existing file is
      replaced.
    * `:mode` - permissions (as for `File.chmod/2`), set before any data is
      written, so for example a secret is never readable by others. Without
      it the file gets the default permissions (umask).
    * `:remove_partial` - `true` (default): a file that could not be written
      completely (or its mode set) is removed, so it is never left looking
      usable; `false`: it is left as it is, for example to look into it. Also
      when `data` is not iodata, which raises `ArgumentError` after the file
      was created.
    """
    @type create_file_option ::
            {:overwrite, boolean()} | {:mode, non_neg_integer()} | {:remove_partial, boolean()}

    @spec create_file(Path.t(), iodata(), [create_file_option()]) ::
            {:ok, Path.t()} | {:error, File.posix() | atom()}
    def create_file(path, data, opts \\ []) do
        options = Keyword.validate!(opts, overwrite: false, mode: nil, remove_partial: true)
        # :exclusive - created here or not at all, never an existing file.
        modes = if options[:overwrite], do: [:write, :binary], else: [:write, :exclusive, :binary]

        with {:ok, file} <- File.open(path, modes) do
            result = write(file, path, data, options[:mode])
            File.close(file)

            case result do
                :ok ->
                    {:ok, path}

                {:raised, error, stacktrace} ->
                    remove_partial(path, options[:remove_partial])
                    reraise error, stacktrace

                error ->
                    remove_partial(path, options[:remove_partial])
                    error
            end
        end
    end

    # Data that is not iodata makes IO.binwrite/2 raise: caught to clean up, then
    # re-raised.
    defp write(file, path, data, mode) do
        with :ok <- set_mode(path, mode), do: IO.binwrite(file, data)
    rescue
        error -> {:raised, error, __STACKTRACE__}
    end

    defp set_mode(_path, nil), do: :ok
    defp set_mode(path, mode), do: File.chmod(path, mode)

    defp remove_partial(path, true), do: File.rm(path)
    defp remove_partial(_path, false), do: :ok
end
