defmodule SetmyInfo.BpmnService.OpenApiTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.BpmnService.OpenApi

    test "documents the engine and lifecycle routes" do
        spec = OpenApi.spec()

        assert spec["openapi"] == "3.1.0"

        paths = [
            "/api/bpmn/instances",
            "/api/bpmn/tasks/{id}/complete",
            "/api/lifecycle/prepare-shutdown"
        ]

        for path <- paths do
            assert Map.has_key?(spec["paths"], path), path
        end
    end

    test "every reference names a schema" do
        spec = OpenApi.spec()
        schemas = spec["components"]["schemas"]

        refs =
            ~r/"#\/components\/schemas\/([A-Za-z]+)"/
            |> Regex.scan(JSON.encode!(spec), capture: :all_but_first)
            |> List.flatten()
            |> Enum.uniq()

        assert refs != []
        assert Enum.all?(refs, &Map.has_key?(schemas, &1))
    end
end
