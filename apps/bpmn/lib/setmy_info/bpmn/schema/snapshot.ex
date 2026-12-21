defmodule SetmyInfo.Bpmn.Schema.Snapshot do
    @moduledoc """
    The engine's (Rodar's) own state of an instance, `bpmn_snapshots`: the
    serialized snapshot of `Rodar.Process.dehydrate/1`, under Rodar's
    instance id. Written at every wait state and at a stop, read when the
    instance is loaded again (`SetmyInfo.Bpmn.Persistence.SnapshotStore`).
    """

    use Ecto.Schema

    @primary_key {:engine_id, :string, autogenerate: false}

    schema "bpmn_snapshots" do
        field(:data, :binary)

        timestamps(type: :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}
end
