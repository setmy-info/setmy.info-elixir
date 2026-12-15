defmodule SetmyInfo.Boot.Mcp.Schema do
    @moduledoc """
    Checks tool arguments against the part of JSON Schema that tool input
    schemas use: `type` (object, string, integer, number, boolean, array),
    `properties`, `required`, `additionalProperties: false`, `enum`,
    `minLength`/`maxLength`, `minimum`/`maximum`, `items`, `maxItems`. Keys
    may be atoms or strings. Other keywords are not checked: validate them
    in the tool as well.

        iex> SetmyInfo.Boot.Mcp.Schema.validate(%{type: "object", required: ["id"]}, %{})
        {:error, "id: is required"}
    """

    @doc "`:ok`, or `{:error, message}` naming every problem by its path."
    @spec validate(map(), term()) :: :ok | {:error, String.t()}
    def validate(schema, value) do
        case errors(schema, value, "") do
            [] -> :ok
            errors -> {:error, Enum.join(errors, "; ")}
        end
    end

    defp errors(schema, value, path) do
        case type_errors(get(schema, :type), value, path) do
            [] -> enum_errors(schema, value, path) ++ kind_errors(schema, value, path)
            errors -> errors
        end
    end

    defp type_errors(nil, _value, _path), do: []
    defp type_errors("object", value, _path) when is_map(value), do: []
    defp type_errors("string", value, _path) when is_binary(value), do: []
    defp type_errors("integer", value, _path) when is_integer(value), do: []
    defp type_errors("number", value, _path) when is_number(value), do: []
    defp type_errors("boolean", value, _path) when is_boolean(value), do: []
    defp type_errors("array", value, _path) when is_list(value), do: []
    defp type_errors(type, _value, path), do: ["#{name(path)}: must be #{article(type)} #{type}"]

    defp enum_errors(schema, value, path) do
        case get(schema, :enum) do
            nil ->
                []

            values ->
                if value in values,
                    do: [],
                    else: ["#{name(path)}: must be one of #{Enum.join(values, ", ")}"]
        end
    end

    defp kind_errors(schema, value, path) when is_map(value) do
        properties = get(schema, :properties) || %{}
        known = Map.new(properties, fn {key, property} -> {to_string(key), property} end)

        required =
            for key <- get(schema, :required) || [],
                not Map.has_key?(value, to_string(key)),
                do: "#{join(path, key)}: is required"

        extra =
            if get(schema, :additionalProperties) == false do
                for key <- Map.keys(value),
                    not Map.has_key?(known, key),
                    do: "#{join(path, key)}: is not allowed"
            else
                []
            end

        nested =
            for {key, property} <- known,
                Map.has_key?(value, key),
                error <- errors(property, value[key], join(path, key)),
                do: error

        required ++ extra ++ nested
    end

    defp kind_errors(schema, value, path) when is_binary(value) do
        length = String.length(value)

        bound(
            get(schema, :minLength),
            &(length < &1),
            "#{name(path)}: must be at least ~p characters"
        ) ++
            bound(
                get(schema, :maxLength),
                &(length > &1),
                "#{name(path)}: must be at most ~p characters"
            )
    end

    defp kind_errors(schema, value, path) when is_number(value) do
        bound(get(schema, :minimum), &(value < &1), "#{name(path)}: must be at least ~p") ++
            bound(get(schema, :maximum), &(value > &1), "#{name(path)}: must be at most ~p")
    end

    defp kind_errors(schema, value, path) when is_list(value) do
        size =
            bound(
                get(schema, :maxItems),
                &(length(value) > &1),
                "#{name(path)}: must have at most ~p items"
            )

        items =
            case get(schema, :items) do
                nil ->
                    []

                item_schema ->
                    value
                    |> Enum.with_index()
                    |> Enum.flat_map(fn {item, index} -> errors(item_schema, item, "#{path}[#{index}]") end)
            end

        size ++ items
    end

    defp kind_errors(_schema, _value, _path), do: []

    defp bound(nil, _failed?, _message), do: []

    defp bound(limit, failed?, message),
        do: if(failed?.(limit), do: [String.replace(message, "~p", to_string(limit))], else: [])

    defp get(schema, key), do: Map.get(schema, key, Map.get(schema, to_string(key)))

    defp join("", key), do: to_string(key)
    defp join(path, key), do: "#{path}.#{key}"

    defp name(""), do: "arguments"
    defp name(path), do: path

    defp article(type) when type in ["object", "integer", "array"], do: "an"
    defp article(_type), do: "a"
end
