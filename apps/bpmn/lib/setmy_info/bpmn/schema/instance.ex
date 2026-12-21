defmodule SetmyInfo.Bpmn.Schema.Instance do
    @moduledoc """
    A process instance, `bpmn_instances`: the engine's state as the API and
    the pages see it. The engine's own state (tokens, gateways) is the
    snapshot in `bpmn_snapshots`, under `engine_id`.

    | `status`     | Meaning                                                          |
    |--------------|------------------------------------------------------------------|
    | `:active`    | runs: steps run, or it waits for a user task or a worker          |
    | `:suspended` | stopped by an admin: no new step starts, no task is completed     |
    | `:incident`  | a step failed after its retries, or was interrupted: an admin retries it |
    | `:completed` | reached its end                                                  |
    | `:terminated`| ended by an admin                                                |
    | `:failed`    | the engine failed it (an error without a boundary event), or it cannot be loaded |

    `variables` are the process data as JSON, written after every step;
    keys beginning with `bpmn_` are the engine's own.
    """

    use Ecto.Schema

    alias SetmyInfo.Bpmn.Schema.Definition

    @statuses [:active, :suspended, :incident, :completed, :terminated, :failed]
    @final [:completed, :terminated, :failed]

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id

    schema "bpmn_instances" do
        field(:tenant_id, :string)
        belongs_to(:definition, Definition, type: :id)
        field(:definition_key, :string)
        field(:definition_version, :integer)
        field(:business_key, :string)
        field(:status, Ecto.Enum, values: @statuses)
        field(:engine_id, :string)
        field(:variables, :map, default: %{})
        field(:error, :string)
        field(:started_by, :string)
        field(:started_at, :utc_datetime_usec)
        field(:ended_at, :utc_datetime_usec)

        timestamps(type: :utc_datetime_usec)
    end

    @type status :: :active | :suspended | :incident | :completed | :terminated | :failed
    @type t :: %__MODULE__{}

    @doc "Every status."
    @spec statuses() :: [status()]
    def statuses, do: @statuses

    @doc "Whether `status` is an end: nothing runs in the instance any more."
    @spec final?(status() | t()) :: boolean()
    def final?(%__MODULE__{status: status}), do: final?(status)
    def final?(status), do: status in @final

    @doc "The JSON view; the engine's own `bpmn_*` variables left out."
    @spec to_view(t()) :: map()
    def to_view(%__MODULE__{} = instance) do
        %{
            id: instance.id,
            definitionId: instance.definition_id,
            definitionKey: instance.definition_key,
            definitionVersion: instance.definition_version,
            businessKey: instance.business_key,
            status: instance.status,
            variables: public_variables(instance.variables),
            error: instance.error,
            startedBy: instance.started_by,
            startedAt: iso8601(instance.started_at),
            endedAt: iso8601(instance.ended_at)
        }
    end

    @doc "`variables` without the engine's own `bpmn_*` keys."
    @spec public_variables(map() | nil) :: map()
    def public_variables(nil), do: %{}

    def public_variables(variables),
        do: Map.reject(variables, fn {key, _value} -> String.starts_with?(key, "bpmn_") end)

    defp iso8601(nil), do: nil
    defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
end
