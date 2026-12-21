defmodule SetmyInfo.Bpmn do
    @moduledoc """
    A multi-tenant BPMN 2.0 engine on Rodar with its state in PostgreSQL:
    the API a service's REST layer calls. Every function takes the caller as
    an `SetmyInfo.Bpmn.Actor` and works on the actor's tenant only. See the
    README of the `bpmn` app.

    | Function                  | Who      |
    |---------------------------|----------|
    | `definitions/1`, `definition/2`, `start/4`, `instances/2`, `instance/2`, `tasks/2`, `task/2`, `claim/2`, `unclaim/2`, `complete/3` | every user, its own |
    | `deploy/2`, `suspend/2`, `resume/2`, `terminate/2`, `retry/2` | admin |
    | `status/0`, `prepare_shutdown/0`, `cancel_shutdown/0`, `drain/1` | the service (its lifecycle) |
    """

    alias SetmyInfo.Bpmn.Actor
    alias SetmyInfo.Bpmn.Definitions
    alias SetmyInfo.Bpmn.Deployments
    alias SetmyInfo.Bpmn.Instances
    alias SetmyInfo.Bpmn.Runtime
    alias SetmyInfo.Bpmn.Schema.Definition
    alias SetmyInfo.Bpmn.Schema.Instance
    alias SetmyInfo.Bpmn.Schema.Step
    alias SetmyInfo.Bpmn.Schema.Task
    alias SetmyInfo.Bpmn.Steps
    alias SetmyInfo.Bpmn.Tasks

    @type error :: Runtime.error()

    @doc "The definitions the actor's tenant may start: the newest version of each key."
    @spec definitions(Actor.t()) :: [Definition.t()]
    def definitions(%Actor{} = actor), do: Definitions.list_visible(actor.tenant_id)

    @doc "The definition `id` with its XML, when the actor's tenant sees it."
    @spec definition(Actor.t(), String.t() | integer()) :: {:ok, Definition.t()} | {:error, error()}
    def definition(%Actor{} = actor, id) do
        case Definitions.get_visible(actor.tenant_id, id) do
            nil -> {:error, :not_found}
            definition -> {:ok, definition}
        end
    end

    @doc """
    An admin deploys `xml` for its tenant: `{:ok, definition, :created | :unchanged}`.
    Shared definitions come from the service's files only.
    """
    @spec deploy(Actor.t(), String.t()) ::
            {:ok, Definition.t(), :created | :unchanged} | {:error, error()}
    def deploy(%Actor{admin: true} = actor, xml) when is_binary(xml),
        do: Deployments.deploy(xml, actor.tenant_id, :api, actor.subject)

    def deploy(%Actor{}, _xml), do: {:error, :forbidden}

    @doc "Starts an instance of the definition `key` with `variables` (a JSON object)."
    @spec start(Actor.t(), String.t(), String.t() | nil, map()) ::
            {:ok, Instance.t()} | {:error, error()}
    def start(%Actor{} = actor, key, business_key \\ nil, variables \\ %{})
        when is_binary(key) and is_map(variables),
        do: Runtime.start_instance(actor, key, business_key, variables)

    @doc "The instances the actor sees, newest first. Option `:status`."
    @spec instances(Actor.t(), keyword()) :: [Instance.t()]
    def instances(%Actor{} = actor, opts \\ []), do: Instances.list_visible(actor, opts)

    @doc "The instance `id` with its steps and tasks: `{:ok, instance, steps, tasks}`."
    @spec instance(Actor.t(), String.t()) ::
            {:ok, Instance.t(), [Step.t()], [Task.t()]} | {:error, error()}
    def instance(%Actor{} = actor, id) do
        case Instances.get_visible(actor, id) do
            nil -> {:error, :not_found}
            instance -> {:ok, instance, Steps.list(instance.id), Tasks.list_for_instance(instance.id)}
        end
    end

    @doc "The open tasks of the actor; option `scope: :all` for all of the tenant's (admin)."
    @spec tasks(Actor.t(), keyword()) :: [Task.t()]
    def tasks(%Actor{} = actor, opts \\ []), do: Tasks.list_for(actor, opts)

    @doc "The task `id`, when the actor may see it."
    @spec task(Actor.t(), String.t()) :: {:ok, Task.t()} | {:error, error()}
    def task(%Actor{} = actor, id) do
        case Tasks.get_for(actor, id) do
            nil -> {:error, :not_found}
            task -> {:ok, task}
        end
    end

    @doc "The actor takes the task."
    @spec claim(Actor.t(), String.t()) :: {:ok, Task.t()} | {:error, error()}
    def claim(%Actor{} = actor, id) do
        with {:ok, task} <- task(actor, id), do: Tasks.claim(task, actor)
    end

    @doc "The actor gives the task back."
    @spec unclaim(Actor.t(), String.t()) :: {:ok, Task.t()} | {:error, error()}
    def unclaim(%Actor{} = actor, id) do
        with {:ok, task} <- task(actor, id), do: Tasks.unclaim(task, actor)
    end

    @doc "The actor completes the task with `variables`; the instance runs on."
    @spec complete(Actor.t(), String.t(), map()) :: {:ok, Task.t()} | {:error, error()}
    def complete(%Actor{} = actor, id, variables \\ %{}) when is_map(variables),
        do: Runtime.complete_task(actor, id, variables)

    @doc "An admin suspends the instance."
    @spec suspend(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def suspend(%Actor{} = actor, id), do: Runtime.suspend(actor, id)

    @doc "An admin resumes the instance."
    @spec resume(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def resume(%Actor{} = actor, id), do: Runtime.resume(actor, id)

    @doc "An admin terminates the instance."
    @spec terminate(Actor.t(), String.t()) :: {:ok, Instance.t()} | {:error, error()}
    def terminate(%Actor{} = actor, id), do: Runtime.terminate_instance(actor, id)

    @doc "An admin retries the failed or interrupted step `id`."
    @spec retry(Actor.t(), String.t()) :: {:ok, Step.t()} | {:error, error()}
    def retry(%Actor{} = actor, id), do: Runtime.retry_step(actor, id)

    @doc "The engine's state: `SetmyInfo.Bpmn.Runtime.status/0`."
    @spec status() :: map()
    def status, do: Runtime.status()

    @doc "No new instances and steps; the running steps go on."
    @spec prepare_shutdown() :: :ok
    def prepare_shutdown, do: Runtime.prepare_shutdown()

    @doc "New instances and steps again."
    @spec cancel_shutdown() :: :ok
    def cancel_shutdown, do: Runtime.cancel_shutdown()

    @doc "Waits at most `timeout` ms until no step runs."
    @spec drain(non_neg_integer()) :: :ok | {:timeout, map()}
    def drain(timeout), do: Runtime.drain(timeout)

    @doc "`:ok` while the runtime runs: an actuator check."
    @spec health() :: :ok | :error
    def health do
        case Process.whereis(Steps.runtime_name()) do
            pid when is_pid(pid) -> :ok
            nil -> :error
        end
    end
end
