defmodule SetmyInfo.Commons.Web.SecurityHeaders do
    @moduledoc """
    A plug that sets the security response headers ADR-0046 requires on every
    response of a service that may face a public network. Put it first in the
    pipeline, before anything that sends a response (`Plug.Static`, a router),
    so that error responses carry the headers too:

        plug SetmyInfo.Commons.Web.SecurityHeaders

    Always set:

    * `x-content-type-options: nosniff` - no MIME sniffing of responses.
    * `x-frame-options: DENY` - no framing (clickjacking).
    * `referrer-policy: strict-origin-when-cross-origin`.

    Set only on HTTPS connections:

    * `strict-transport-security: max-age=31536000; includeSubDomains` (HSTS).
      Browsers ignore HSTS over plain HTTP, and sending it there would only
      mislead. Turning on TLS (see `SetmyInfo.Commons.Web.Endpoint`) turns
      HSTS on with it, with no change here.

    Options:

    * `:headers` - extra headers or replacements, as `{name, value}` pairs
      with lower-case names, for example
      `headers: [{"content-security-policy", "default-src 'self'"}]` or
      `headers: [{"x-frame-options", "SAMEORIGIN"}]`.
    * `:hsts` - the HSTS value, or `false` to never send it.

    Needs `plug`, which `commons` declares as an optional dependency: a
    project that uses this plug already has it through `plug_cowboy`.
    """

    # A module plug: init/1 and call/2. No `@behaviour Plug` (nor `@impl`): plug
    # is an optional dependency of commons, and without it (a consumer that only
    # uses the other modules, e.g. through Mix.install) commons still compiles,
    # quietly; this module is then just never called.
    @compile {:no_warn_undefined, Plug.Conn}

    @default_headers [
        {"x-content-type-options", "nosniff"},
        {"x-frame-options", "DENY"},
        {"referrer-policy", "strict-origin-when-cross-origin"}
    ]

    @default_hsts "max-age=31536000; includeSubDomains"

    def init(opts) do
        opts = Keyword.validate!(opts, headers: [], hsts: @default_hsts)
        extra = opts[:headers]
        names = Enum.map(extra, &elem(&1, 0))

        %{
            headers: Enum.reject(@default_headers, &(elem(&1, 0) in names)) ++ extra,
            hsts: opts[:hsts]
        }
    end

    def call(conn, %{headers: headers, hsts: hsts}) do
        conn
        |> Plug.Conn.merge_resp_headers(headers)
        |> put_hsts(hsts)
    end

    # A map pattern, not %Plug.Conn{}: plug is an optional dependency of commons,
    # and a struct pattern would make commons fail to compile without it.
    defp put_hsts(%{scheme: :https} = conn, hsts) when is_binary(hsts),
        do: Plug.Conn.put_resp_header(conn, "strict-transport-security", hsts)

    defp put_hsts(conn, _hsts), do: conn
end
