defmodule SetmyInfo.Boot.Security.Authentication do
    @moduledoc """
    Plug that authenticates a request by its `Authorization: Bearer <JWT>`
    header and assigns `conn.assigns.principal`:

      * no `Authorization` header: `principal` is `nil` - public routes still
        work, protected ones answer 401 through `SetmyInfo.Boot.Web.authorized/3`;
      * a valid token: a `SetmyInfo.Boot.Security.Principal`;
      * anything else (another scheme, an invalid or expired token): 401 with
        `WWW-Authenticate: Bearer error="invalid_token"` (RFC 6750), halted.

        plug SetmyInfo.Boot.Security.Authentication, otp_app: :my_service

    The settings are read from the app's configuration
    (`SetmyInfo.Boot.Configuration`) on every request, so they come from the
    profile and the environment of the running service:

        smi:
            security:
                jwt:
                    algorithm: HS256
                    secret: ""
                    publicKey: ""
                    issuer: ""
                    audience: ""
                    rolesClaim: roles
                    tenantClaim: tenantId

    `algorithm` is `HS256` (`secret`, at least 32 bytes) or `EdDSA`
    (`publicKey`: the Ed25519 public key as PEM, hex or base64, see
    `SetmyInfo.Cryptography.Signing.decode_public_key/1`). Only tokens of the
    configured algorithm are accepted.

    Place it before `Plug.Parsers`: a request with a bad token is refused
    before its body is read.
    """

    @behaviour Plug

    import Plug.Conn

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Security.Jwt
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Web
    alias SetmyInfo.Cryptography.Signing

    @impl Plug
    def init(opts), do: Keyword.fetch!(opts, :otp_app)

    @impl Plug
    def call(conn, app) do
        case get_req_header(conn, "authorization") do
            [] -> assign(conn, :principal, nil)
            [authorization] -> authenticate(conn, app, authorization)
            _several -> unauthorized(conn)
        end
    end

    @doc """
    The JWT settings of `app` from its configuration: `:algorithm`, `:secret`,
    `:public_key`, `:issuer`, `:audience`, `:roles_claim` and `:tenant_claim`.
    """
    @spec settings(atom()) :: keyword()
    def settings(app) do
        [
            algorithm: Configuration.get(app, "smi.security.jwt.algorithm", "HS256"),
            secret: Configuration.get(app, "smi.security.jwt.secret", ""),
            public_key: Configuration.get(app, "smi.security.jwt.publicKey", ""),
            issuer: Configuration.get(app, "smi.security.jwt.issuer", ""),
            audience: Configuration.get(app, "smi.security.jwt.audience", ""),
            roles_claim: Configuration.get(app, "smi.security.jwt.rolesClaim", "roles"),
            tenant_claim: Configuration.get(app, "smi.security.jwt.tenantClaim", "tenantId")
        ]
    end

    @doc """
    The key tokens are verified with: the secret for `HS256`,
    `{:eddsa, public_key}` for `EdDSA`. Raises `ArgumentError` for another
    algorithm or a public key that cannot be read.
    """
    @spec key(keyword()) :: Jwt.key()
    def key(settings) do
        case settings[:algorithm] do
            "HS256" ->
                settings[:secret]

            "EdDSA" ->
                case Signing.decode_public_key(settings[:public_key]) do
                    {:ok, public_key} -> {:eddsa, public_key}
                    :error -> raise ArgumentError, "the JWT publicKey is not an Ed25519 public key"
                end

            algorithm ->
                raise ArgumentError, "the JWT algorithm #{inspect(algorithm)} is not HS256 or EdDSA"
        end
    end

    @doc """
    Checks the settings of `app` at start, so a service without a usable key
    does not start: raises `ArgumentError` naming the overrides.
    """
    @spec validate!(atom()) :: :ok
    def validate!(app) do
        app |> settings() |> key() |> Jwt.check_key!()
    rescue
        error in ArgumentError ->
            reraise ArgumentError,
                    "#{inspect(app)}: smi.security.jwt - #{Exception.message(error)}; set algorithm and " <>
                        "secret or publicKey in the profile's application yaml, or with " <>
                        "SMI_SECURITY_JWT_ALGORITHM, SMI_SECURITY_JWT_SECRET, SMI_SECURITY_JWT_PUBLIC_KEY",
                    __STACKTRACE__
    end

    defp authenticate(conn, app, authorization) do
        settings = settings(app)

        with [scheme, token] <- String.split(authorization, " ", parts: 2),
             "bearer" <- String.downcase(scheme),
             {:ok, claims} <- Jwt.verify(String.trim(token), key(settings), settings) do
            assign(conn, :principal, Principal.from_claims(claims, settings))
        else
            _invalid -> unauthorized(conn)
        end
    end

    defp unauthorized(conn) do
        conn
        |> put_resp_header("www-authenticate", ~s(Bearer error="invalid_token"))
        |> Web.json(401, %{error: "unauthorized"})
        |> halt()
    end
end
