defmodule SetmyInfo.Boot.Security.RevocationFileTest do
    @moduledoc "Integration tier: revoked tokens from a file on disk, read on every request."
    use ExUnit.Case, async: false

    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Security.Revocation
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    @moduletag :integration
    @moduletag :tmp_dir

    @app :boot_revocation_file_test

    setup %{tmp_dir: dir} do
        file = Path.join(dir, "revoked.txt")
        jwt = %{"revokedFile" => file}

        Configuration.put(@app, %ApplicationConfig{
            merged_configuration: %{"smi" => %{"security" => %{"jwt" => jwt}}}
        })

        %{revoked_file: file}
    end

    defp call(jti) do
        conn(:get, "/")
        |> assign(:principal, %Principal{tenant_id: "t1", claims: %{"jti" => jti}})
        |> Revocation.call(@app)
    end

    test "the jti values of the file, comments and empty lines skipped", %{revoked_file: file} do
        File.write!(file, "# revoked\r\n revoked-1 \n\nrevoked-2\n")
        assert Revocation.revoked(file) == ["revoked-1", "revoked-2"]
    end

    test "a listed jti gets 401 invalid_token, another passes; a new line works without restart", %{
        revoked_file: file
    } do
        File.write!(file, "revoked-1\n")

        conn = call("revoked-1")
        assert conn.halted
        assert conn.status == 401
        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_token")]
        refute call("other").halted

        File.write!(file, "revoked-1\nother\n")
        assert call("other").status == 401
    end

    test "a missing file revokes nothing", %{revoked_file: file} do
        refute File.exists?(file)
        refute call("revoked-1").halted
    end
end
