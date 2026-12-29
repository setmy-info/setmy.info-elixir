defmodule SetmyInfo.Boot.OpenApiTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Boot.OpenApi

    test "the frame: version, bearer token, actuator paths, the Error schema" do
        document = OpenApi.document(:setmy_info_boot_unknown, [])

        assert document["openapi"] == "3.1.0"
        assert document["info"]["title"] == "setmy_info_boot_unknown"
        assert document["info"]["version"] == ""
        assert document["components"]["securitySchemes"]["bearerAuth"]["scheme"] == "bearer"
        assert Map.keys(document["components"]["schemas"]) == ["Error"]

        assert Map.keys(document["paths"]) == [
                 "/actuator/health",
                 "/actuator/health/liveness",
                 "/actuator/health/readiness",
                 "/actuator/info"
               ]

        assert document["paths"]["/actuator/health"]["get"]["responses"]["503"]
        refute document["paths"]["/actuator/info"]["get"]["responses"]["503"]
    end

    test "the service's own title, paths and schemas" do
        document =
            OpenApi.document(:elixir,
                title: "orders",
                description: "Orders",
                paths: %{"/api/orders" => %{"get" => %{"security" => OpenApi.bearer()}}},
                schemas: %{"Order" => %{"type" => "object"}}
            )

        assert document["info"]["title"] == "orders"
        assert document["info"]["description"] == "Orders"
        assert document["paths"]["/api/orders"]["get"]["security"] == [%{"bearerAuth" => []}]
        assert document["paths"]["/actuator/info"]
        assert Map.keys(document["components"]["schemas"]) == ["Error", "Order"]
    end

    test "short forms" do
        assert OpenApi.ref("Order") == %{"$ref" => "#/components/schemas/Order"}

        assert OpenApi.error("Not found") == %{
                 "description" => "Not found",
                 "content" => %{"application/json" => %{"schema" => OpenApi.ref("Error")}}
               }
    end
end
