defmodule SetmyInfo.Bpmn.Schema.Step do
    @moduledoc """
    A worker step of an instance, `bpmn_steps`: one run of a BPMN service task
    by its worker (an Elixir module or a CLI command). A loop
    or a retry of the same task is the same step with a higher `attempt`;
    reaching the task again later is a new step.

    | `status`       | Meaning                                                        |
    |----------------|----------------------------------------------------------------|
    | `:pending`     | waits to run: the service prepares a shutdown, the instance is suspended, too many run, or a retry waits for its backoff |
    | `:running`     | its worker runs, on `node`                                     |
    | `:completed`   | done, `output` went into the instance's variables              |
    | `:failed`      | failed after `retries` attempts: the instance has an incident  |
    | `:interrupted` | was running when the service stopped; a resumable worker continues by itself at the next start, any other waits for a retry |
    | `:canceled`    | the instance was terminated                                    |

    `input` is the instance's variables when the step was reached, so a step
    can run again after a restart.
    """

    use Ecto.Schema

    alias SetmyInfo.Bpmn.Schema.Instance

    @statuses [:pending, :running, :completed, :failed, :interrupted, :canceled]

    @foreign_key_type :binary_id

    schema "bpmn_steps" do
        belongs_to(:instance, Instance)
        field(:tenant_id, :string)
        field(:element_id, :string)
        field(:name, :string)
        field(:worker, :string)
        field(:status, Ecto.Enum, values: @statuses)
        field(:attempt, :integer, default: 0)
        field(:retries, :integer, default: 0)
        field(:input, :map)
        field(:output, :map)
        field(:error, :string)
        field(:node, :string)
        field(:available_at, :utc_datetime_usec)
        field(:started_at, :utc_datetime_usec)
        field(:ended_at, :utc_datetime_usec)

        timestamps(type: :utc_datetime_usec)
    end

    @type status :: :pending | :running | :completed | :failed | :interrupted | :canceled
    @type t :: %__MODULE__{}

    @doc "The statuses of a step that has not ended: it holds the instance's token."
    @spec open_statuses() :: [status()]
    def open_statuses, do: [:pending, :running, :failed, :interrupted]

    @doc "The JSON view."
    @spec to_view(t()) :: map()
    def to_view(%__MODULE__{} = step) do
        %{
            id: step.id,
            instanceId: step.instance_id,
            elementId: step.element_id,
            name: step.name || step.element_id,
            worker: step.worker,
            status: step.status,
            attempt: step.attempt,
            retries: step.retries,
            output: step.output,
            error: step.error,
            node: step.node,
            startedAt: iso8601(step.started_at),
            endedAt: iso8601(step.ended_at)
        }
    end

    defp iso8601(nil), do: nil
    defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
end
