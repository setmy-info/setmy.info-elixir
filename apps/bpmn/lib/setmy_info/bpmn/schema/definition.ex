defmodule SetmyInfo.Bpmn.Schema.Definition do
    @moduledoc """
    A deployed BPMN process definition, `bpmn_definitions`: one row per
    version. `key` is the `id` of the BPMN `<process>`; a deploy of changed XML
    under the same key is the next `version`, the same XML again is no new
    version (`checksum`). Running instances stay on the version they were
    started with.

    `tenant_id` `nil`: deployed from the service's own files (`source: :file`)
    and shared by every tenant. Otherwise deployed by the tenant's admin over
    the API (`source: :api`) and seen by that tenant only.
    """

    use Ecto.Schema

    schema "bpmn_definitions" do
        field(:tenant_id, :string)
        field(:key, :string)
        field(:name, :string)
        field(:version, :integer)
        field(:xml, :string)
        field(:checksum, :string)
        field(:source, Ecto.Enum, values: [:file, :api])
        field(:deployed_by, :string)

        timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    @type t :: %__MODULE__{}

    @doc "The JSON view; the XML only with `xml: true`."
    @spec to_view(t(), keyword()) :: map()
    def to_view(%__MODULE__{} = definition, opts \\ []) do
        view = %{
            id: definition.id,
            key: definition.key,
            name: definition.name || definition.key,
            version: definition.version,
            shared: is_nil(definition.tenant_id),
            source: definition.source,
            deployedBy: definition.deployed_by,
            insertedAt: iso8601(definition.inserted_at)
        }

        if Keyword.get(opts, :xml, false), do: Map.put(view, :xml, definition.xml), else: view
    end

    defp iso8601(nil), do: nil
    defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
end
