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

    # A fixed page, read when boot is compiled: nothing of a request or the configuration is in it.
    @swagger_ui_file Path.expand("../../../priv/swagger-ui.html", __DIR__)
    @external_resource @swagger_ui_file
    @swagger_ui_page File.read!(@swagger_ui_file)

    @doc "Whether `path` (a boolean switch) is `true` in `app`'s configuration."
    @spec enabled?(atom(), String.t()) :: boolean()
    def enabled?(app, path), do: Configuration.get(app, path, false) == true

    @doc "`spec` as JSON when `smi.apiDocs.enabled`, 404 otherwise."
    @spec open_api(Plug.Conn.t(), atom(), map()) :: Plug.Conn.t()
    def open_api(conn, app, spec) do
        if enabled?(app, "smi.apiDocs.enabled"), do: Web.json(conn, 200, spec), else: not_found(conn)
    end

    @doc """
    The Swagger UI page over `/v3/api-docs` when `smi.apiDocs.enabled`, 404
    otherwise. A fixed page (`priv/swagger-ui.html`), Swagger UI 5 from the CDN.
    """
    @spec swagger_ui(Plug.Conn.t(), atom()) :: Plug.Conn.t()
    def swagger_ui(conn, app) do
        if enabled?(app, "smi.apiDocs.enabled") do
            conn
            |> put_resp_content_type("text/html")
            |> send_resp(200, @swagger_ui_page)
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
end
