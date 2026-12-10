defmodule SetmyInfo.Boot.HtmlTest do
    use ExUnit.Case, async: true

    import Plug.Test

    alias SetmyInfo.Boot.Html

    doctest SetmyInfo.Boot.Html

    defp render(template, assigns),
        do: EEx.eval_string(template, [assigns: assigns], engine: SetmyInfo.Boot.Html.Engine)

    @attack ~s|<script>alert('x')</script>"onmouseover="alert(1)&|

    test "every output is escaped, in text and in attributes" do
        html = render(~s(<p title="<%= @name %>"><%= @name %></p>), name: @attack)

        refute html =~ "<script>"
        refute html =~ ~s("onmouseover=")

        assert html ==
                 ~s|<p title="&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;&quot;onmouseover=&quot;alert(1)&amp;">| <>
                     ~s|&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;&quot;onmouseover=&quot;alert(1)&amp;</p>|
    end

    test "loops and conditions keep the template's markup, escape the values once" do
        template =
            "<ul><%= for item <- @items do %><li><%= item %></li><% end %></ul><%= if @show do %><b>&</b><% end %>"

        assert render(template, items: ["a&b", "<i>"], show: true) ==
                 "<ul><li>a&amp;b</li><li>&lt;i&gt;</li></ul><b>&</b>"

        assert render(template, items: [], show: false) == "<ul></ul>"
    end

    test "nil, numbers and atoms are text; only {:safe, _} is markup; other terms are refused" do
        assert render("<%= @a %>|<%= @b %>|<%= @c %>", a: nil, b: 4.5, c: :ok) == "|4.5|ok"
        assert render("<%= @a %>", a: {:safe, ["<b>", "x", "</b>"]}) == "<b>x</b>"
        assert_raise ArgumentError, fn -> render("<%= @a %>", a: %{}) end
    end

    test "a missing assign is an error, not an empty value" do
        assert_raise KeyError, fn -> render("<%= @missing %>", []) end
    end

    test "send/3 answers text/html with the strict Content-Security-Policy" do
        conn = Html.send(conn(:get, "/"), 200, "<p>Tere</p>")

        assert conn.status == 200
        assert conn.resp_body == "<p>Tere</p>"
        assert ["text/html" <> _charset] = Plug.Conn.get_resp_header(conn, "content-type")

        assert Plug.Conn.get_resp_header(conn, "content-security-policy") == [
                 Html.content_security_policy()
               ]

        assert Html.content_security_policy() =~ "script-src 'self'"
    end
end
