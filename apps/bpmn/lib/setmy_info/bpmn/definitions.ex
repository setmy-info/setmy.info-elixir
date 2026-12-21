defmodule SetmyInfo.Bpmn.Definitions do
    @moduledoc """
    The deployed process definitions in `bpmn_definitions`, per tenant, and
    their models (`SetmyInfo.Bpmn.Model`), read once per definition and kept
    in `:persistent_term`. A tenant sees its own definitions and the shared
    ones (`tenant_id` `nil`, the service's files); of the same key its own
    wins. Deploying, which also validates with the engine, is
    `SetmyInfo.Bpmn.Deployments`.
    """

    import Ecto.Query

    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Model
    alias SetmyInfo.Bpmn.Schema.Definition

    # Everything but the XML, for lists.
    @list_fields [
        :id,
        :tenant_id,
        :key,
        :name,
        :version,
        :checksum,
        :source,
        :deployed_by,
        :inserted_at
    ]

    @doc "The definition `id`, any tenant's, or `nil`: for the engine itself."
    @spec get(integer()) :: Definition.t() | nil
    def get(id), do: Config.repo().get(Definition, id)

    @doc "The definition `id` (an integer or its text) when `tenant_id` sees it, or `nil`."
    @spec get_visible(String.t(), integer() | String.t()) :: Definition.t() | nil
    def get_visible(tenant_id, id) when is_binary(id) do
        case Integer.parse(id) do
            {id, ""} -> get_visible(tenant_id, id)
            _not_an_id -> nil
        end
    end

    def get_visible(tenant_id, id) when is_integer(id) do
        query = Definition |> where([d], d.id == ^id) |> visible(tenant_id)
        Config.repo().one(query)
    end

    @doc "The newest version of each key `tenant_id` sees, without the XML, by key."
    @spec list_visible(String.t()) :: [Definition.t()]
    def list_visible(tenant_id) do
        query =
            Definition
            |> visible(tenant_id)
            |> select([d], struct(d, ^@list_fields))
            |> order_by([d], asc: d.key, desc: d.version)

        definitions = Config.repo().all(query)

        definitions
        |> Enum.group_by(& &1.key)
        |> Enum.map(fn {_key, versions} -> preferred(versions) end)
        |> Enum.sort_by(& &1.key)
    end

    @doc "The newest version of `key` `tenant_id` sees, its own before a shared one, or `nil`."
    @spec latest_visible(String.t(), String.t()) :: Definition.t() | nil
    def latest_visible(tenant_id, key) do
        query = Definition |> where([d], d.key == ^key) |> visible(tenant_id)

        case Config.repo().all(query) do
            [] -> nil
            versions -> preferred(versions)
        end
    end

    @doc "The newest version of `key` of exactly `tenant_id` (`nil`: the shared ones), or `nil`."
    @spec latest(String.t() | nil, String.t()) :: Definition.t() | nil
    def latest(tenant_id, key) do
        query =
            Definition
            |> where([d], d.key == ^key)
            |> owned_by(tenant_id)
            |> order_by([d], desc: d.version)
            |> limit(1)

        Config.repo().one(query)
    end

    @doc "Inserts `definition` (all fields set by `SetmyInfo.Bpmn.Deployments`)."
    @spec insert(Definition.t()) :: {:ok, Definition.t()} | {:error, Ecto.Changeset.t()}
    def insert(%Definition{} = definition) do
        changeset =
            definition
            |> Ecto.Changeset.change()
            |> Ecto.Changeset.unique_constraint([:tenant_id, :key, :version],
                name: :bpmn_definitions_tenant_id_key_version_index
            )

        Config.repo().insert(changeset)
    end

    @doc """
    The model of the definition `id`: `{:ok, model, definition}` (the
    definition without its XML), read from the database once and then kept.
    """
    @spec model(integer()) :: {:ok, Model.t(), Definition.t()} | {:error, String.t()}
    def model(id) do
        case :persistent_term.get({__MODULE__, id}, nil) do
            {model, definition} -> {:ok, model, definition}
            nil -> load_model(id)
        end
    end

    @doc "Keeps the parsed `model` of `definition`, so `model/1` does not read it again."
    @spec put_model(Definition.t(), Model.t()) :: :ok
    def put_model(%Definition{} = definition, %Model{} = model),
        do: :persistent_term.put({__MODULE__, definition.id}, {model, %{definition | xml: nil}})

    defp load_model(id) do
        with %Definition{} = definition <- get(id),
             {:ok, model} <- Model.parse(definition.xml) do
            put_model(definition, model)
            {:ok, model, %{definition | xml: nil}}
        else
            nil -> {:error, "no BPMN definition #{id}"}
            {:error, reason} -> {:error, reason}
        end
    end

    # The tenant's own versions win over the shared ones; then the newest.
    defp preferred(versions),
        do: Enum.max_by(versions, &{not is_nil(&1.tenant_id), &1.version})

    defp visible(query, tenant_id),
        do: where(query, [d], d.tenant_id == ^tenant_id or is_nil(d.tenant_id))

    defp owned_by(query, nil), do: where(query, [d], is_nil(d.tenant_id))
    defp owned_by(query, tenant_id), do: where(query, [d], d.tenant_id == ^tenant_id)
end
