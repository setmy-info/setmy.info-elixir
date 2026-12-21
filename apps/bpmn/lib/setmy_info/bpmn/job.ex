defmodule SetmyInfo.Bpmn.Job do
    @moduledoc """
    What a `SetmyInfo.Bpmn.Worker` gets: one run of one service task.

      * `type` - the worker type, `headers` - the task's headers (strings,
        `${name}` templates not filled in: `SetmyInfo.Bpmn.Variables.render/2`);
      * `variables` - the instance's variables when the task was reached;
      * `attempt` - 1 for the first run, higher for a retry or a resume;
      * `source` - `:file` for a definition of the service's own files,
        `:api` for one a tenant deployed: a worker that runs anything on the
        machine checks it (`SetmyInfo.Bpmn.Workers.Cli`).
    """

    alias SetmyInfo.Bpmn.Variables

    @enforce_keys [:step_id, :instance_id, :tenant_id, :element_id, :type]
    defstruct step_id: nil,
              instance_id: nil,
              tenant_id: nil,
              element_id: nil,
              name: nil,
              type: nil,
              headers: %{},
              variables: %{},
              attempt: 1,
              source: :file

    @type t :: %__MODULE__{
            step_id: integer(),
            instance_id: String.t(),
            tenant_id: String.t(),
            element_id: String.t(),
            name: String.t() | nil,
            type: String.t(),
            headers: %{String.t() => String.t()},
            variables: map(),
            attempt: pos_integer(),
            source: :file | :api
          }

    @doc "The header `name` with its `${...}` templates filled in from the variables, or `default`."
    @spec header(t(), String.t(), String.t() | nil) :: String.t() | nil
    def header(%__MODULE__{} = job, name, default \\ nil) do
        case Map.get(job.headers, name) do
            nil -> default
            value -> Variables.render(value, job.variables)
        end
    end
end
