defmodule SetmyInfo.Bpmn.Instances do
    @moduledoc """
    The process instances in `bpmn_instances`. Every read for a caller takes
    an `SetmyInfo.Bpmn.Actor`: its tenant's rows only, and of those the
    instances it started unless it is an admin. The changes of an instance's
    state are the runtime's (`SetmyInfo.Bpmn.Runtime`).
    """

    import Ecto.Query

    alias SetmyInfo.Bpmn.Actor
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance

    @list_limit 500

    @doc "The instance `id`, any tenant's, or `nil`: for the engine itself."
    @spec get(String.t()) :: Instance.t() | nil
    def get(id) do
        case Ecto.UUID.cast(id) do
            {:ok, uuid} -> Config.repo().get(Instance, uuid)
            :error -> nil
        end
    end

    @doc "The instance `id` when `actor` may see it, or `nil`."
    @spec get_visible(Actor.t(), String.t()) :: Instance.t() | nil
    def get_visible(%Actor{} = actor, id) do
        case get(id) do
            %Instance{tenant_id: tenant_id} = instance when tenant_id == actor.tenant_id ->
                if actor.admin or instance.started_by == actor.subject, do: instance

            _other ->
                nil
        end
    end

    @doc """
    The instances `actor` may see, newest first, at most 500. Option
    `:status`, one status or a list.
    """
    @spec list_visible(Actor.t(), keyword()) :: [Instance.t()]
    def list_visible(%Actor{} = actor, opts \\ []) do
        query =
            Instance
            |> where([i], i.tenant_id == ^actor.tenant_id)
            |> own_unless_admin(actor)
            |> with_status(Keyword.get(opts, :status))
            |> order_by([i], desc: i.started_at)
            |> limit(@list_limit)

        Config.repo().all(query)
    end

    @doc "The instances that have not ended, of every tenant: what the runtime loads at start."
    @spec unfinished() :: [Instance.t()]
    def unfinished do
        query = where(Instance, [i], i.status in [:active, :suspended, :incident])
        Config.repo().all(query)
    end

    @doc "Counts the instances by status, of every tenant: `%{active: 3, ...}`."
    @spec counts() :: %{optional(Instance.status()) => non_neg_integer()}
    def counts do
        query = from(i in Instance, group_by: i.status, select: {i.status, count(i.id)})
        rows = Config.repo().all(query)
        Map.new(rows)
    end

    @doc "A new `:active` instance of `definition` for `actor`, not yet in the engine."
    @spec create!(Definition.t(), Actor.t(), String.t() | nil, map()) :: Instance.t()
    def create!(%Definition{} = definition, %Actor{} = actor, business_key, variables) do
        Config.repo().insert!(%Instance{
            tenant_id: actor.tenant_id,
            definition_id: definition.id,
            definition_key: definition.key,
            definition_version: definition.version,
            business_key: business_key,
            status: :active,
            variables: variables,
            started_by: actor.subject,
            started_at: DateTime.utc_now()
        })
    end

    @doc "Changes `instance`."
    @spec update!(Instance.t(), keyword()) :: Instance.t()
    def update!(%Instance{} = instance, changes) do
        changeset = Ecto.Changeset.change(instance, changes)
        Config.repo().update!(changeset)
    end

    defp own_unless_admin(query, %Actor{admin: true}), do: query
    defp own_unless_admin(query, %Actor{subject: nil}), do: where(query, [i], false)

    defp own_unless_admin(query, %Actor{subject: subject}),
        do: where(query, [i], i.started_by == ^subject)

    defp with_status(query, nil), do: query

    defp with_status(query, statuses) when is_list(statuses),
        do: where(query, [i], i.status in ^statuses)

    defp with_status(query, status), do: where(query, [i], i.status == ^status)
end
