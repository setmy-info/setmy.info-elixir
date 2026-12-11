defmodule SetmyInfo.Boot.Html.Engine do
    @moduledoc """
    The EEx engine of `SetmyInfo.Boot.Html`: `EEx.Engine` with `@assigns`, as
    `EEx.SmartEngine` but a missing assign raises `KeyError` instead of
    being empty, and every `<%= %>` passed through
    `SetmyInfo.Boot.Html.escape/1`. A nested block (`for`, `if`) is template
    markup, already escaped inside: it comes back as `{:safe, binary}`.
    """

    @behaviour EEx.Engine

    alias SetmyInfo.Boot.Html

    @impl EEx.Engine
    def init(opts), do: EEx.Engine.init(opts)

    @impl EEx.Engine
    def handle_body(state), do: EEx.Engine.handle_body(state)

    @impl EEx.Engine
    def handle_begin(state), do: EEx.Engine.handle_begin(state)

    @impl EEx.Engine
    def handle_end(state), do: {:safe, EEx.Engine.handle_end(state)}

    @impl EEx.Engine
    def handle_text(state, meta, text), do: EEx.Engine.handle_text(state, meta, text)

    @impl EEx.Engine
    def handle_expr(state, "=", expr) do
        expr = Macro.prewalk(expr, &assign/1)
        EEx.Engine.handle_expr(state, "=", quote(do: Html.escape(unquote(expr))))
    end

    def handle_expr(state, marker, expr),
        do: EEx.Engine.handle_expr(state, marker, Macro.prewalk(expr, &assign/1))

    defp assign({:@, meta, [{name, _, context}]}) when is_atom(name) and is_atom(context),
        do: quote(line: meta[:line] || 0, do: Access.fetch!(var!(assigns), unquote(name)))

    defp assign(expr), do: expr
end
