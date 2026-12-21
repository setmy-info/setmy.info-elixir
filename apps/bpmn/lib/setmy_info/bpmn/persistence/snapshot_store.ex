defmodule SetmyInfo.Bpmn.Persistence.SnapshotStore do
    @moduledoc """
    Rodar's persistence adapter (`Rodar.Persistence`) on PostgreSQL: the
    snapshots of the instances in `bpmn_snapshots`, so an instance survives
    a restart of the service. Rodar writes one at every wait state
    (`auto_dehydrate`); the runtime writes one more at a stop and removes it
    when the instance ends. `SetmyInfo.BpmnStarter` configures it:

        config :rodar, :persistence,
            adapter: SetmyInfo.Bpmn.Persistence.SnapshotStore,
            auto_dehydrate: true

    The snapshot is serialized by Rodar's own serializer (its tokens, sets
    and timers made storable) and read back with it.

    Rodar's application starts the configured adapter as a child of its own
    supervisor. This one has no process: the table is the service's
    repository, so `start_link/1` answers `:ignore`.
    """

    @behaviour Rodar.Persistence

    import Ecto.Query

    require Logger

    alias Rodar.Persistence.Serializer
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Schema.Snapshot

    @doc false
    @spec child_spec(term()) :: Supervisor.child_spec()
    def child_spec(opts) do
        %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, type: :worker}
    end

    @doc "Nothing to start: `:ignore`, which Rodar's supervisor accepts."
    @spec start_link(term()) :: :ignore
    def start_link(_opts), do: :ignore

    @impl Rodar.Persistence
    def save(engine_id, snapshot) do
        row = %Snapshot{engine_id: engine_id, data: Serializer.serialize(snapshot)}
        upsert = [on_conflict: {:replace, [:data, :updated_at]}, conflict_target: :engine_id]

        case Config.repo().insert(row, upsert) do
            {:ok, _row} -> :ok
            {:error, changeset} -> {:error, changeset}
        end
    rescue
        error ->
            Logger.error("BPMN snapshot #{engine_id} not saved: #{Exception.message(error)}")
            {:error, error}
    end

    @impl Rodar.Persistence
    def load(engine_id) do
        case Config.repo().get(Snapshot, engine_id) do
            %Snapshot{data: data} -> {:ok, Serializer.deserialize(data)}
            nil -> {:error, :not_found}
        end
    end

    @impl Rodar.Persistence
    def delete(engine_id) do
        Config.repo().delete_all(where(Snapshot, [s], s.engine_id == ^engine_id))
        :ok
    end

    @impl Rodar.Persistence
    def list do
        Config.repo().all(select(Snapshot, [s], s.engine_id))
    end
end
