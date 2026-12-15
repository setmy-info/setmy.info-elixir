defmodule SetmyInfo.Boot.Security.Revocation do
    @moduledoc """
    Plug refusing revoked tokens: after `SetmyInfo.Boot.Security.Authentication`,
    a token whose `jti` is listed in `smi.security.jwt.revokedFile` gets 401,
    the same answer as an invalid token.

        plug SetmyInfo.Boot.Security.Authentication, otp_app: :my_service
        plug SetmyInfo.Boot.Security.Revocation, otp_app: :my_service

        smi:
            security:
                jwt:
                    revokedFile: ""

    The file is a text file of `jti` values, one per line; empty lines and
    lines starting with `#` are skipped. It is read on every request with a
    token that has a `jti`, so a revocation works without a restart. No
    file, or none configured, revokes nothing; a token without `jti` can't
    be revoked this way (give long-lived tokens one: `smi-jwt-create` does).
    """

    @behaviour Plug

    import Plug.Conn

    require Logger

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Web

    @impl Plug
    def init(opts), do: Keyword.fetch!(opts, :otp_app)

    @impl Plug
    def call(%{assigns: %{principal: %Principal{claims: %{"jti" => jti}} = principal}} = conn, app)
        when is_binary(jti) do
        if jti in revoked(Configuration.get(app, "smi.security.jwt.revokedFile", "")) do
            Logger.warning(
                "Rejected revoked token jti=#{inspect(jti)} tenant=#{inspect(principal.tenant_id)}"
            )

            conn
            |> put_resp_header("www-authenticate", ~s(Bearer error="invalid_token"))
            |> Web.json(401, %{error: "unauthorized"})
            |> halt()
        else
            conn
        end
    end

    def call(conn, _app), do: conn

    @doc "The revoked `jti` values of `file`; none when it is not configured or can't be read."
    @spec revoked(Path.t() | nil) :: [String.t()]
    def revoked(file) when file in [nil, ""], do: []

    def revoked(file) do
        case File.read(file) do
            {:ok, text} ->
                for line <- String.split(text, ["\r\n", "\n"]),
                    line = String.trim(line),
                    line != "" and not String.starts_with?(line, "#"),
                    do: line

            {:error, _reason} ->
                []
        end
    end
end
