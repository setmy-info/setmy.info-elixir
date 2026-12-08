defmodule SetmyInfo.Commons.WebTest do
    @moduledoc """
    Unit tier: the HTTP edge helpers of ADR-0046, in memory. The endpoint
    options are built from a test-only application environment (no server is
    started); the security headers are checked with `Plug.Test`.
    """

    # The endpoint tests write one application environment, :commons_web_test.
    use ExUnit.Case, async: false

    import Plug.Test

    alias SetmyInfo.Commons.Web.{Endpoint, SecurityHeaders}

    @app :commons_web_test

    setup do
        on_exit(fn ->
            for {key, _value} <- Application.get_all_env(@app), do: Application.delete_env(@app, key)
        end)

        Application.put_env(@app, :port, 48_999)
        :ok
    end

    describe "Endpoint.child_spec/2 - HTTP, the default" do
        test "plain HTTP on 127.0.0.1 with the tight defaults" do
            assert {Plug.Cowboy, spec} = Endpoint.child_spec(@app, SomePlug)
            assert spec[:scheme] == :http
            assert spec[:plug] == SomePlug

            options = spec[:options]
            assert options[:port] == 48_999
            assert options[:ip] == {127, 0, 0, 1}

            assert options[:protocol_options] == [
                     idle_timeout: 30_000,
                     request_timeout: 10_000,
                     max_keepalive: 100
                   ]

            assert options[:transport_options] == [max_connections: 1024]
            refute Keyword.has_key?(options, :certfile)
            refute Keyword.has_key?(options, :versions)
        end

        test "bind address, protocol options and connection limit come from the environment" do
            Application.put_env(@app, :bind, "0.0.0.0")
            Application.put_env(@app, :protocol_options, request_timeout: 5_000)
            Application.put_env(@app, :max_connections, 10)

            options = Endpoint.options(@app, :http)

            assert options[:ip] == {0, 0, 0, 0}
            # Merged over the defaults: only the given key changes.
            assert options[:protocol_options][:request_timeout] == 5_000
            assert options[:protocol_options][:idle_timeout] == 30_000
            assert options[:transport_options] == [max_connections: 10]
        end

        test "a missing or invalid port is a configuration error" do
            Application.delete_env(@app, :port)

            assert_raise ArgumentError, ~r/:port must be an integer/, fn ->
                Endpoint.child_spec(@app, SomePlug)
            end

            Application.put_env(@app, :port, "48101")

            assert_raise ArgumentError, ~r/:port must be an integer/, fn ->
                Endpoint.child_spec(@app, SomePlug)
            end
        end

        test "an unknown scheme is refused" do
            Application.put_env(@app, :scheme, :ftp)

            assert_raise ArgumentError, ~r/:scheme must be :http or :https/, fn ->
                Endpoint.child_spec(@app, SomePlug)
            end
        end
    end

    describe "Endpoint.child_spec/2 - HTTPS, prepared" do
        test "TLS 1.3/1.2 only, strong ciphers, the configured files" do
            Application.put_env(@app, :scheme, :https)

            Application.put_env(@app, :tls,
                certfile: "/etc/tls/server.crt",
                keyfile: "/etc/tls/server.key",
                cacertfile: "/etc/tls/chain.crt",
                unknown: "dropped"
            )

            assert {Plug.Cowboy, spec} = Endpoint.child_spec(@app, SomePlug)
            assert spec[:scheme] == :https

            options = spec[:options]
            assert options[:certfile] == "/etc/tls/server.crt"
            assert options[:keyfile] == "/etc/tls/server.key"
            assert options[:cacertfile] == "/etc/tls/chain.crt"
            assert options[:versions] == [:"tlsv1.3", :"tlsv1.2"]
            assert options[:cipher_suite] == :strong
            refute Keyword.has_key?(options, :unknown)
        end

        test "HTTPS without certificate or key does not fall back to HTTP" do
            Application.put_env(@app, :scheme, :https)
            assert_raise ArgumentError, ~r/certfile/, fn -> Endpoint.child_spec(@app, SomePlug) end

            Application.put_env(@app, :tls, certfile: "/etc/tls/server.crt", keyfile: "")
            assert_raise ArgumentError, ~r/keyfile/, fn -> Endpoint.child_spec(@app, SomePlug) end
        end
    end

    describe "Endpoint.parse_bind!/1" do
        test "IPv4, IPv6 and tuples" do
            assert Endpoint.parse_bind!("127.0.0.1") == {127, 0, 0, 1}
            assert Endpoint.parse_bind!("::") == {0, 0, 0, 0, 0, 0, 0, 0}
            assert Endpoint.parse_bind!({10, 0, 0, 1}) == {10, 0, 0, 1}
        end

        test "host names and garbage are refused" do
            for bad <- ["localhost", "127.0.0", "", :any, nil] do
                assert_raise ArgumentError, fn -> Endpoint.parse_bind!(bad) end
            end
        end
    end

    describe "SecurityHeaders" do
        defp headers_for(conn, opts \\ []) do
            conn
            |> SecurityHeaders.call(SecurityHeaders.init(opts))
            |> Plug.Conn.send_resp(200, "ok")
            |> Map.fetch!(:resp_headers)
            |> Map.new()
        end

        test "sets the ADR-0046 headers on a plain HTTP response, without HSTS" do
            headers = headers_for(conn(:get, "/"))

            assert headers["x-content-type-options"] == "nosniff"
            assert headers["x-frame-options"] == "DENY"
            assert headers["referrer-policy"] == "strict-origin-when-cross-origin"
            refute Map.has_key?(headers, "strict-transport-security")
        end

        test "adds HSTS on HTTPS" do
            headers = headers_for(conn(:get, "https://example.com/"))
            assert headers["strict-transport-security"] == "max-age=31536000; includeSubDomains"
        end

        test "extra headers are added, and replace a default of the same name" do
            headers =
                headers_for(conn(:get, "/"),
                    headers: [
                        {"x-frame-options", "SAMEORIGIN"},
                        {"content-security-policy", "default-src 'self'"}
                    ]
                )

            assert headers["x-frame-options"] == "SAMEORIGIN"
            assert headers["content-security-policy"] == "default-src 'self'"
            assert headers["x-content-type-options"] == "nosniff"
        end

        test "hsts: false never sends HSTS" do
            headers = headers_for(conn(:get, "https://example.com/"), hsts: false)
            refute Map.has_key?(headers, "strict-transport-security")
        end

        test "unknown options are refused" do
            assert_raise ArgumentError, fn -> SecurityHeaders.init(hstss: false) end
        end
    end
end
