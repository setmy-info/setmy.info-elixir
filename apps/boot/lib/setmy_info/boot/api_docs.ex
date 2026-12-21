defmodule SetmyInfo.Boot.ApiDocs do
    @moduledoc """
    API documentation pages, as springdoc and Spring GraphQL's GraphiQL serve
    them, each on only when the configuration says so:

    | Path               | Switch                          | Answer                                   |
    |--------------------|---------------------------------|------------------------------------------|
    | `/v3/api-docs`     | `smi.apiDocs.enabled`           | the service's OpenAPI document, JSON     |
    | `/swagger-ui.html` | `smi.apiDocs.enabled`           | Swagger UI over `/v3/api-docs`           |
    | `/graphiql`        | `smi.graphql.graphiql.enabled`  | GraphQL Playground over `/graphql`       |

    Switched off they answer 404. The service writes the OpenAPI document
    itself, a map, and calls these functions from its router:

        get "/v3/api-docs", do: ApiDocs.open_api(conn, :my_service, OpenApi.spec())
        get "/swagger-ui.html", do: ApiDocs.swagger_ui(conn, :my_service)
        match "/graphiql", do: ApiDocs.graphiql(conn, :my_service, @graphiql)

    The pages load Swagger UI and GraphQL Playground from the jsdelivr CDN,
    so the browser needs the internet; the service does not. `graphiql/3`
    needs `absinthe_plug`, which a service with GraphQL has; `boot` does not
    depend on it.
    """

    @compile {:no_warn_undefined, Absinthe.Plug.GraphiQL}

    import Plug.Conn

    alias Absinthe.Plug.GraphiQL
    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Web

    @swagger_ui_version "5"

    @doc "Whether `path` (a boolean switch) is `true` in `app`'s configuration."
    @spec enabled?(atom(), String.t()) :: boolean()
    def enabled?(app, path), do: Configuration.get(app, path, false) == true

    @doc "`spec` as JSON when `smi.apiDocs.enabled`, 404 otherwise."
    @spec open_api(Plug.Conn.t(), atom(), map()) :: Plug.Conn.t()
    def open_api(conn, app, spec) do
        if enabled?(app, "smi.apiDocs.enabled"), do: Web.json(conn, 200, spec), else: not_found(conn)
    end

    @doc "The Swagger UI page over `url` when `smi.apiDocs.enabled`, 404 otherwise."
    @spec swagger_ui(Plug.Conn.t(), atom(), String.t()) :: Plug.Conn.t()
    # Sobelow's XSS.SendResp flags every variable sent as text/html. The page is a constant
    # with the app's name (HTML-escaped) and the spec's URL (a JSON string with < > & escaped)
    # from the router's code, nothing of the request.
    # sobelow_skip ["XSS.SendResp"]
    def swagger_ui(conn, app, url \\ "/v3/api-docs") do
        if enabled?(app, "smi.apiDocs.enabled") do
            conn
            |> put_resp_content_type("text/html")
            |> send_resp(200, swagger_ui_page(Atom.to_string(app), url))
        else
            not_found(conn)
        end
    end

    @doc """
    `Absinthe.Plug.GraphiQL` with `graphiql_opts` (its `init/1` result) when
    `smi.graphql.graphiql.enabled`, 404 otherwise.
    """
    @spec graphiql(Plug.Conn.t(), atom(), term()) :: Plug.Conn.t()
    def graphiql(conn, app, graphiql_opts) do
        if enabled?(app, "smi.graphql.graphiql.enabled"),
            do: GraphiQL.call(conn, graphiql_opts),
            else: not_found(conn)
    end

    defp not_found(conn), do: Web.json(conn, 404, %{error: "not_found"})

    # A JSON string that cannot end the <script> element or start markup inside it.
    defp script_string(text) do
        text
        |> JSON.encode!()
        |> String.replace("<", "\\u003c")
        |> String.replace(">", "\\u003e")
        |> String.replace("&", "\\u0026")
    end

    defp swagger_ui_page(title, url) do
        cdn = "https://cdn.jsdelivr.net/npm/swagger-ui-dist@#{@swagger_ui_version}"

        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <title>#{Plug.HTML.html_escape(title)} - Swagger UI</title>
        <link rel="stylesheet" href="#{cdn}/swagger-ui.css">
        </head>
        <body>
        <div id="swagger-ui"></div>
        <script src="#{cdn}/swagger-ui-bundle.js"></script>
        <script>
        window.ui = SwaggerUIBundle({url: #{script_string(url)}, dom_id: "#swagger-ui", persistAuthorization: true});
        </script>
        </body>
        </html>
        """
    end
end
