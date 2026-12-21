defmodule SetmyInfo.Bpmn.Variables do
    @moduledoc """
    Process variables as JSON: what is stored in `bpmn_instances.variables`,
    given to workers and shown by the API. And `${name}` templates over them,
    for worker headers and task assignments.
    """

    @doc """
    `data` (the engine's process data) as JSON-ready values: string keys,
    atoms as strings, tuples, pids and functions as their `inspect/1` text.
    """
    @spec sanitize(term()) :: term()
    def sanitize(data) when is_map(data) and not is_struct(data),
        do: Map.new(data, fn {key, value} -> {key(key), sanitize(value)} end)

    def sanitize(%DateTime{} = time), do: DateTime.to_iso8601(time)
    def sanitize(%Date{} = date), do: Date.to_iso8601(date)
    def sanitize(data) when is_struct(data), do: data |> Map.from_struct() |> sanitize()
    def sanitize(data) when is_list(data), do: Enum.map(data, &sanitize/1)

    def sanitize(data) when is_binary(data) or is_number(data) or is_boolean(data) or is_nil(data),
        do: data

    def sanitize(data) when is_atom(data), do: Atom.to_string(data)
    def sanitize(data), do: inspect(data)

    @doc "Whether `variables` are at most `max_bytes` as JSON."
    @spec within?(map(), pos_integer()) :: boolean()
    def within?(variables, max_bytes),
        do: variables |> sanitize() |> JSON.encode!() |> byte_size() <= max_bytes

    @doc """
    `text` with every `${name}` replaced by the variable `name` of
    `variables`; `${order.id}` is a path into a map. A missing variable is
    empty, a map or a list is its JSON.

        iex> SetmyInfo.Bpmn.Variables.render("job-${order.id}", %{"order" => %{"id" => 7}})
        "job-7"
    """
    @spec render(String.t() | nil, map()) :: String.t() | nil
    def render(nil, _variables), do: nil

    def render(text, variables) when is_binary(text) do
        Regex.replace(~r/\$\{([A-Za-z0-9_.\-]+)\}/, text, fn _match, path ->
            variables |> lookup(String.split(path, ".")) |> text()
        end)
    end

    defp lookup(value, []), do: value
    defp lookup(%{} = map, [key | rest]), do: map |> Map.get(key) |> lookup(rest)
    defp lookup(_value, _path), do: nil

    defp text(nil), do: ""
    defp text(value) when is_binary(value), do: value
    defp text(value) when is_number(value) or is_boolean(value), do: to_string(value)
    defp text(value), do: value |> sanitize() |> JSON.encode!()

    defp key(key) when is_binary(key), do: key
    defp key(key) when is_atom(key), do: Atom.to_string(key)
    defp key(key), do: inspect(key)
end
