defmodule SetmyInfo.Bpmn.Tasks do
    @moduledoc """
    The tasklist: the user tasks in `bpmn_tasks` (`SetmyInfo.Bpmn.Schema.Task`).

    The runtime opens a task when an instance waits at a user task and
    cancels it when the instance goes on without it (`sync/4`). A user sees
    the open tasks of its tenant that are assigned to it, or unassigned with
    one of its roles among the candidate roles, or with no candidates at
    all; an admin sees all of the tenant's (`scope: :all`).
    """

    import Ecto.Query

    alias SetmyInfo.Bpmn.Actor
    alias SetmyInfo.Bpmn.Config
    alias SetmyInfo.Bpmn.Model
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Task
    alias SetmyInfo.Bpmn.Variables

    @list_limit 500

    @doc """
    The open tasks of `actor`, oldest first, with their instance. Option
    `:scope`: `:mine` (default) or `:all`, the tenant's every open task, for
    an admin.
    """
    @spec list_for(Actor.t(), keyword()) :: [Task.t()]
    def list_for(%Actor{} = actor, opts \\ []) do
        query =
            Task
            |> where([t], t.tenant_id == ^actor.tenant_id and t.status == :open)
            |> scope(actor, Keyword.get(opts, :scope, :mine))
            |> order_by([t], asc: t.inserted_at)
            |> limit(@list_limit)
            |> preload(:instance)

        Config.repo().all(query)
    end

    @doc "The tasks of the instance, oldest first."
    @spec list_for_instance(String.t()) :: [Task.t()]
    def list_for_instance(instance_id) do
        query = Task |> where([t], t.instance_id == ^instance_id) |> order_by([t], asc: t.inserted_at)
        Config.repo().all(query)
    end

    @doc "The task `id` of `actor`'s tenant when `actor` may see it, with its instance, or `nil`."
    @spec get_for(Actor.t(), String.t()) :: Task.t() | nil
    def get_for(%Actor{} = actor, id) do
        with {:ok, uuid} <- Ecto.UUID.cast(id),
             %Task{} = task <- Config.repo().get_by(Task, id: uuid, tenant_id: actor.tenant_id),
             true <- visible?(task, actor) do
            Config.repo().preload(task, :instance)
        else
            _not_found -> nil
        end
    end

    @doc """
    Whether `actor` may complete `task`: an admin, the assignee, or - while
    nobody has it - a candidate (any user when it has no candidate roles).
    """
    @spec may_work?(Task.t(), Actor.t()) :: boolean()
    def may_work?(%Task{} = task, %Actor{} = actor) do
        cond do
            actor.admin -> true
            is_binary(task.assignee) -> task.assignee == actor.subject
            true -> candidate?(task, actor)
        end
    end

    @doc "`actor` takes the open `task`: `{:error, :invalid_state}` when someone else has it."
    @spec claim(Task.t(), Actor.t()) :: {:ok, Task.t()} | {:error, :invalid_state | :forbidden}
    def claim(%Task{status: :open, assignee: nil} = task, %Actor{subject: subject} = actor)
        when is_binary(subject) do
        if candidate?(task, actor) or actor.admin,
            do: {:ok, update!(task, assignee: subject)},
            else: {:error, :forbidden}
    end

    def claim(%Task{status: :open, assignee: subject} = task, %Actor{subject: subject}),
        do: {:ok, task}

    def claim(%Task{}, %Actor{}), do: {:error, :invalid_state}

    @doc "The assignee (or an admin) gives the open `task` back to the candidates."
    @spec unclaim(Task.t(), Actor.t()) :: {:ok, Task.t()} | {:error, :invalid_state | :forbidden}
    def unclaim(%Task{status: :open, assignee: assignee} = task, %Actor{} = actor)
        when is_binary(assignee) do
        if assignee == actor.subject or actor.admin,
            do: {:ok, update!(task, assignee: nil)},
            else: {:error, :forbidden}
    end

    def unclaim(%Task{}, %Actor{}), do: {:error, :invalid_state}

    @doc "`task` was completed by `actor` with `variables`."
    @spec mark_completed(Task.t(), Actor.t(), map()) :: Task.t()
    def mark_completed(%Task{} = task, %Actor{} = actor, variables) do
        update!(task,
            status: :completed,
            assignee: task.assignee || actor.subject,
            variables: Variables.sanitize(variables),
            completed_by: actor.subject,
            completed_at: DateTime.utc_now()
        )
    end

    @doc """
    Brings the open tasks of `instance` in line with the user tasks the
    engine waits at (`waiting`, element ids): a new task for each one
    without an open task - its name, assignment and form from `model`,
    the `${...}` templates filled in from `variables` - and the open tasks
    of the others canceled.
    """
    @spec sync(Instance.t(), [String.t()], Model.t() | nil, map()) :: :ok
    def sync(%Instance{} = instance, waiting, model, variables) do
        open = list_open(instance.id)
        open_elements = MapSet.new(open, & &1.element_id)

        open
        |> Enum.reject(&(&1.element_id in waiting))
        |> Enum.each(&update!(&1, status: :canceled))

        waiting
        |> Enum.reject(&MapSet.member?(open_elements, &1))
        |> Enum.each(&open_task(instance, &1, model, variables))
    end

    @doc "Cancels the open tasks of the instance (it ended)."
    @spec cancel_open(String.t()) :: non_neg_integer()
    def cancel_open(instance_id) do
        query = where(Task, [t], t.instance_id == ^instance_id and t.status == :open)
        now = DateTime.utc_now()
        {count, _rows} = Config.repo().update_all(query, set: [status: :canceled, updated_at: now])
        count
    end

    defp list_open(instance_id) do
        query = where(Task, [t], t.instance_id == ^instance_id and t.status == :open)
        Config.repo().all(query)
    end

    defp open_task(instance, element_id, model, variables) do
        task = (model && Model.task(model, element_id)) || %{}

        Config.repo().insert!(%Task{
            instance_id: instance.id,
            tenant_id: instance.tenant_id,
            element_id: element_id,
            name: Map.get(task, :name),
            assignee: blank_to_nil(Variables.render(Map.get(task, :assignee), variables)),
            candidate_roles: task |> Map.get(:candidate_roles, []) |> render_all(variables),
            form: Map.get(task, :form, []),
            status: :open
        })
    end

    defp render_all(names, variables) do
        names
        |> Enum.flat_map(&String.split(Variables.render(&1, variables), ",", trim: true))
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
    end

    defp blank_to_nil(""), do: nil
    defp blank_to_nil(value), do: value

    defp scope(query, %Actor{admin: true}, :all), do: query

    defp scope(query, %Actor{} = actor, _mine) do
        subject = actor.subject || ""
        roles = actor.roles
        mine = dynamic([t], t.assignee == ^subject)

        candidate =
            dynamic([t], fragment("? && ?", t.candidate_roles, type(^roles, {:array, :string})))

        for_everyone = dynamic([t], fragment("cardinality(?) = 0", t.candidate_roles))
        where(query, ^dynamic([t], ^mine or (is_nil(t.assignee) and (^candidate or ^for_everyone))))
    end

    defp visible?(task, actor), do: actor.admin or may_work?(task, actor)

    defp candidate?(%Task{candidate_roles: []}, _actor), do: true

    defp candidate?(%Task{candidate_roles: roles}, actor),
        do: Enum.any?(roles, &(&1 in actor.roles))

    defp update!(task, changes) do
        changeset = Ecto.Changeset.change(task, changes)
        Config.repo().update!(changeset)
    end
end
