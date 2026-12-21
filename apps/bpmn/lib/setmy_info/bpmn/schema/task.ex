defmodule SetmyInfo.Bpmn.Schema.Task do
    @moduledoc """
    A user task waiting for a person, `bpmn_tasks`: the tasklist.

    Who may work on it comes from the BPMN `userTask`: `assignee` (one
    subject, the `sub` of a token) and `candidate_roles` (the
    `candidateGroups`, matched against the token's roles). Both may be
    `${variable}` templates, filled in when the task is created. A task
    without either is for every user of the tenant. A candidate claims it
    (`assignee` set) before or by completing it.

    `form` is the list of fields to ask for (`camunda:formField`:
    `id`, `label`, `type`, `default`); the page shows an editor of the
    variables without one.

    | `status`     | Meaning                                        |
    |--------------|------------------------------------------------|
    | `:open`      | waits for a person                             |
    | `:completed` | done by `completed_by`, `variables` given      |
    | `:canceled`  | the instance went on without it (a boundary event) or ended |
    """

    use Ecto.Schema

    alias SetmyInfo.Bpmn.Schema.Instance

    @primary_key {:id, :binary_id, autogenerate: true}
    @foreign_key_type :binary_id

    schema "bpmn_tasks" do
        belongs_to(:instance, Instance)
        field(:tenant_id, :string)
        field(:element_id, :string)
        field(:name, :string)
        field(:assignee, :string)
        field(:candidate_roles, {:array, :string}, default: [])
        field(:form, {:array, :map}, default: [])
        field(:status, Ecto.Enum, values: [:open, :completed, :canceled])
        field(:variables, :map)
        field(:completed_by, :string)
        field(:completed_at, :utc_datetime_usec)

        timestamps(type: :utc_datetime_usec)
    end

    @type t :: %__MODULE__{}

    @doc "The JSON view; `instance` (a preloaded `Instance`) adds its key and business key."
    @spec to_view(t()) :: map()
    def to_view(%__MODULE__{} = task) do
        view = %{
            id: task.id,
            instanceId: task.instance_id,
            elementId: task.element_id,
            name: task.name || task.element_id,
            assignee: task.assignee,
            candidateRoles: task.candidate_roles,
            form: task.form,
            status: task.status,
            variables: task.variables,
            completedBy: task.completed_by,
            completedAt: iso8601(task.completed_at),
            createdAt: iso8601(task.inserted_at)
        }

        Map.merge(view, instance_view(task.instance))
    end

    defp instance_view(%Instance{} = instance),
        do: %{
            definitionKey: instance.definition_key,
            businessKey: instance.business_key,
            instanceStatus: instance.status
        }

    defp instance_view(_not_loaded), do: %{}

    defp iso8601(nil), do: nil
    defp iso8601(%DateTime{} = time), do: DateTime.to_iso8601(time)
end
