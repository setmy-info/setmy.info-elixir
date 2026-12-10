defmodule SetmyInfo.ExampleService.Pages do
    @moduledoc """
    Server-side HTML pages of the example service: EEx templates under
    `templates/`, compiled with the escaping engine of `SetmyInfo.Boot.Html`.

    `/greeting?name=<script>alert(1)</script>` shows the name as text: the
    template writes it into the title, a heading, an attribute and a list,
    escaped everywhere.
    """

    require EEx

    @template Path.join(__DIR__, "templates/greeting.html.eex")
    @external_resource @template

    EEx.function_from_file(:def, :greeting_page, @template, [:assigns],
        engine: SetmyInfo.Boot.Html.Engine
    )

    @doc "The assigns of the greeting page for the `name` query parameter (any value, or none)."
    @spec greeting_assigns(term(), [String.t()]) :: keyword()
    def greeting_assigns(name, profiles) do
        name = if is_binary(name) and name != "", do: String.slice(name, 0, 100), else: "World"

        [
            name: name,
            letters: String.graphemes(name),
            profiles: profiles,
            version: to_string(Application.spec(:example_service, :vsn) || ""),
            now: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
        ]
    end
end
