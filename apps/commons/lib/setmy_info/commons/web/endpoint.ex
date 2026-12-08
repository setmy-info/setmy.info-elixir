defmodule SetmyInfo.Commons.Web.Endpoint do
    @moduledoc """
    Builds the `Plug.Cowboy` child spec of a service's HTTP endpoint from that
    application's environment, so that the bind address, the scheme, TLS and
    the timeouts are configuration (`config/config.exs`, overridden at start
    by `config/runtime.exs` and environment variables) and never code, as
    ADR-0046 requires. One place for the edge settings of every service:

        children = [SetmyInfo.Commons.Web.Endpoint.child_spec(:my_app, MyApp.Web)]

    ## Application environment of `app`

    | Key                 | Default                                    | Meaning                                                      |
    |---------------------|--------------------------------------------|--------------------------------------------------------------|
    | `:port`             | required                                   | TCP port                                                     |
    | `:bind`             | `"127.0.0.1"`                              | Address to listen on, a string or an `:inet` tuple           |
    | `:scheme`           | `:http`                                    | `:http`, or `:https` to serve TLS                            |
    | `:tls`              | `[]`                                       | `certfile:`, `keyfile:` (both required for `:https`), optional `cacertfile:` (chain) |
    | `:protocol_options` | `idle_timeout: 30_000, request_timeout: 10_000, max_keepalive: 100` | Cowboy protocol options, merged over the defaults |
    | `:max_connections`  | `1024`                                     | Ranch connection limit; more connections wait to be accepted |

    The defaults are tighter than Cowboy's own: a slow or idle client is cut
    off sooner and one client cannot hold a connection forever. Raise them
    per app when a real use needs it, not globally.

    ## HTTPS

    With `scheme: :https` the endpoint serves only TLS 1.3 and 1.2, with
    `Plug.SSL`'s strong cipher list. `SetmyInfo.Commons.Web.SecurityHeaders`
    then also sends HSTS. The certificate and key files must be readable by the
    service user; `Plug.SSL` checks that they exist at start and fails the
    start otherwise, which is wanted: a service that was meant to serve TLS
    must not quietly fall back to plain HTTP.
    """

    @default_bind "127.0.0.1"
    @default_protocol_options [idle_timeout: 30_000, request_timeout: 10_000, max_keepalive: 100]
    @default_max_connections 1024
    @tls_versions [:"tlsv1.3", :"tlsv1.2"]

    @doc """
    The `{Plug.Cowboy, options}` child spec of `app`'s endpoint serving `plug`.
    Raises `ArgumentError` for a missing `:port`, an unparsable `:bind`, an
    unknown `:scheme`, or `:https` without `certfile:` and `keyfile:`.
    """
    @spec child_spec(atom(), module()) :: {module(), keyword()}
    def child_spec(app, plug) do
        scheme = Application.get_env(app, :scheme, :http)
        {Plug.Cowboy, scheme: scheme, plug: plug, options: options(app, scheme)}
    end

    @doc """
    The options given to `Plug.Cowboy` under `:options`: port, address,
    protocol and transport options, and for `:https` the TLS options.
    """
    @spec options(atom(), :http | :https) :: keyword()
    def options(app, scheme) do
        port = fetch_port!(app)

        [
            port: port,
            ip: parse_bind!(Application.get_env(app, :bind, @default_bind)),
            protocol_options:
                Keyword.merge(@default_protocol_options, Application.get_env(app, :protocol_options, [])),
            transport_options: [
                max_connections: Application.get_env(app, :max_connections, @default_max_connections)
            ]
        ] ++ scheme_options(app, scheme)
    end

    defp fetch_port!(app) do
        case Application.get_env(app, :port) do
            port when is_integer(port) and port in 0..65_535 ->
                port

            other ->
                raise ArgumentError, "#{app}: :port must be an integer 0..65535, got: #{inspect(other)}"
        end
    end

    @doc """
    `"127.0.0.1"`, `"0.0.0.0"`, `"::"` and the like as an `:inet` address
    tuple; a tuple is returned as it is.
    """
    @spec parse_bind!(String.t() | :inet.ip_address()) :: :inet.ip_address()
    def parse_bind!(address) when is_tuple(address), do: address

    def parse_bind!(address) when is_binary(address) do
        case :inet.parse_strict_address(String.to_charlist(address)) do
            {:ok, ip} ->
                ip

            {:error, _reason} ->
                raise ArgumentError, "not an IP address to bind to: #{inspect(address)}"
        end
    end

    def parse_bind!(address),
        do: raise(ArgumentError, "not an IP address to bind to: #{inspect(address)}")

    defp scheme_options(_app, :http), do: []

    defp scheme_options(app, :https) do
        tls = Application.get_env(app, :tls, [])

        for key <- [:certfile, :keyfile], tls[key] in [nil, ""] do
            raise ArgumentError, "#{app}: scheme :https needs tls: [#{key}: ...]"
        end

        Keyword.take(tls, [:certfile, :keyfile, :cacertfile]) ++
            [cipher_suite: :strong, versions: @tls_versions]
    end

    defp scheme_options(app, other),
        do: raise(ArgumentError, "#{app}: :scheme must be :http or :https, got: #{inspect(other)}")
end
