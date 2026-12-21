defmodule SetmyInfo.Bpmn.Worker do
    @moduledoc """
    A worker runs the BPMN service tasks of one type - the job worker of
    Camunda 8, the external task worker of Camunda 7. The type is the
    `zeebe:taskDefinition type` (or `camunda:topic`) of the task; the worker
    gets a `SetmyInfo.Bpmn.Job` with the task's headers and the instance's
    variables, and answers:

      * `{:ok, variables}` - done; the map (string keys) is merged into the
        instance's variables;
      * `{:error, reason}` - failed; tried again up to the task's retries,
        then an incident an admin retries;
      * `{:bpmn_error, code, message}` - a business error. For a worker run
        in the engine (`async: "false"` header) it goes to the task's error
        boundary event; otherwise it is an incident, as `{:error, ...}`.

    Workers run outside the engine, in a task of their own, one per step: a
    long one (a command that runs for an hour) blocks nothing. A step can run
    more than once (a retry, a restart after the service was killed), so a
    worker should be idempotent: the same job twice has the effect of once.

        defmodule MyService.Workers.Invoice do
            @behaviour SetmyInfo.Bpmn.Worker

            @impl true
            def execute(%SetmyInfo.Bpmn.Job{variables: %{"orderId" => id}}) do
                {:ok, %{"invoiceId" => MyService.Invoices.create!(id)}}
            end
        end

    Register it under its type in the service's configuration
    (`smi.bpmn.workers: {invoice: MyService.Workers.Invoice}`) or in the
    starter's `:workers` option. Built-in: `SetmyInfo.Bpmn.Workers`.
    """

    alias SetmyInfo.Bpmn.Job

    @type result :: {:ok, map()} | {:error, String.t()} | {:bpmn_error, String.t(), String.t()}

    @doc "Runs `job`."
    @callback execute(job :: Job.t()) :: result()

    @doc """
    Whether a step that was running when the service stopped continues by
    itself at the next start (`true`), or waits for an admin's retry
    (`false`, the default). Only for workers whose job can run again safely
    from its start. A task's header `resumable` overrides it per task.
    """
    @callback resumable?() :: boolean()

    @optional_callbacks resumable?: 0
end
