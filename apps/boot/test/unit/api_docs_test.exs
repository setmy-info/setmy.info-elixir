defmodule SetmyInfo.Boot.ApiDocsTest do
    use ExUnit.Case, async: true

    import Plug.Test

    alias SetmyInfo.Boot.ApiDocs
    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Commons.Config.Application, as: ApplicationConfig

    setup_all do
        on = %{"apiDocs" => %{"enabled" => true}, "graphql" => %{"graphiql" => %{"enabled" => true}}}
        Configuration.put(:boot_api_docs_on, %ApplicationConfig{merged_configuration: %{"smi" => on}})
        off = %{"apiDocs" => %{"enabled" => "true"}}

        Configuration.put(:boot_api_docs_off, %ApplicationConfig{
            merged_configuration: %{"smi" => off}
        })

        :ok
    end

    test "switched on: the OpenAPI JSON and the Swagger UI page over it" do
        conn =
            ApiDocs.open_api(conn(:get, "/v3/api-docs"), :boot_api_docs_on, %{"openapi" => "3.1.0"})

        assert conn.status == 200
        assert JSON.decode!(conn.resp_body) == %{"openapi" => "3.1.0"}

        conn = ApiDocs.swagger_ui(conn(:get, "/swagger-ui.html"), :boot_api_docs_on)
        assert conn.status == 200
        assert ["text/html" <> _charset] = Plug.Conn.get_resp_header(conn, "content-type")
        assert conn.resp_body =~ ~s(SwaggerUIBundle({url: "/v3/api-docs")
        assert conn.resp_body =~ "<title>boot_api_docs_on - Swagger UI</title>"
    end

    test "switched off, or not exactly true, everything is 404" do
        for app <- [:boot_api_docs_off] do
            assert ApiDocs.open_api(conn(:get, "/"), app, %{}).status == 404
            assert ApiDocs.swagger_ui(conn(:get, "/"), app).status == 404
            assert ApiDocs.graphiql(conn(:get, "/"), app, %{}).status == 404
            refute ApiDocs.enabled?(app, "smi.apiDocs.enabled")
        end

        assert ApiDocs.enabled?(:boot_api_docs_on, "smi.graphql.graphiql.enabled")
    end
end
