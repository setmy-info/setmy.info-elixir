defmodule SetmyInfo.Boot.Html do
    @moduledoc """
    Server-side HTML pages, the place of Thymeleaf: stdlib EEx templates
    compiled with `SetmyInfo.Boot.Html.Engine`, which HTML-escapes every
    `<%= %>` output. Escaping cannot be forgotten: text from a request, the
    database or anywhere else is written as text, never as markup (no XSS).

        require EEx

        EEx.function_from_file(:defp, :greeting_page, "lib/my_service/templates/greeting.html.eex",
            [:assigns], engine: SetmyInfo.Boot.Html.Engine)

        get "/greeting" do
            Html.send(conn, 200, greeting_page(name: conn.query_params["name"]))
        end

    In the template `@name` is the assign, and `<%= @name %>` is escaped.
    `<%= for ... do %>...<% end %>` blocks are markup of the template itself,
    so they are not escaped twice. Only `{:safe, iodata}` is written as it is:
    produce it only from markup you wrote, never from input.

    Escaping makes values safe in element text and in quoted attribute values
    (`value="<%= @name %>"`). It does not make input a safe URL (`href`,
    `src`: `javascript:`), script or style: never put input there.

    `send/3` adds a strict Content-Security-Policy, so even markup that got
    through would not run inline scripts or load anything from elsewhere.
    """

    import Plug.Conn

    @content_security_policy "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self'; " <>
                               "object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"

    @doc "The Content-Security-Policy of the pages: everything from the service itself only."
    @spec content_security_policy() :: String.t()
    def content_security_policy, do: @content_security_policy

    @doc """
    `value` as HTML text: `&`, `<`, `>`, `"` and `'` escaped. `nil` is empty,
    lists are escaped element by element, `{:safe, iodata}` is kept as it is.

        iex> SetmyInfo.Boot.Html.escape(~s|<script>alert("x")</script>|)
        "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;"
    """
    @spec escape(term()) :: String.t()
    def escape({:safe, iodata}), do: IO.iodata_to_binary(iodata)
    def escape(nil), do: ""
    def escape(value) when is_binary(value), do: Plug.HTML.html_escape(value)
    def escape(value) when is_list(value), do: Enum.map_join(value, &escape/1)
    def escape(value) when is_atom(value) or is_number(value), do: value |> to_string() |> escape()

    def escape(value),
        do:
            raise(ArgumentError, "a template can write text, numbers and lists, not #{inspect(value)}")

    @doc "Sends `html` (a rendered page) as `text/html` with the pages' Content-Security-Policy."
    @spec send(Plug.Conn.t(), pos_integer(), iodata()) :: Plug.Conn.t()
    # Sobelow's XSS.SendResp flags every variable sent as text/html. `html` is a page of
    # SetmyInfo.Boot.Html.Engine, whose every output is escaped, under the strict CSP above.
    # sobelow_skip ["XSS.SendResp"]
    def send(conn, status, html) do
        conn
        |> put_resp_header("content-security-policy", @content_security_policy)
        |> put_resp_content_type("text/html")
        |> send_resp(status, html)
    end
end
