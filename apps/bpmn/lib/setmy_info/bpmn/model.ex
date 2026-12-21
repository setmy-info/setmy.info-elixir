defmodule SetmyInfo.Bpmn.Model do
    @moduledoc """
    What the engine needs from a BPMN file beyond what Rodar executes: the
    process' key and name, and for each service and user task its worker,
    headers, assignment and form. Read from the standard elements and the
    extension elements of the common modelers, so a file drawn in Camunda
    Modeler (Camunda 7 or 8 target) works as it is:

    | What               | Camunda 8 (Zeebe)                               | Camunda 7                              |
    |--------------------|-------------------------------------------------|----------------------------------------|
    | worker type        | `<zeebe:taskDefinition type="cli"/>`            | `camunda:type="external" camunda:topic="cli"` |
    | retries            | `<zeebe:taskDefinition retries="3"/>`           | header `retries`                       |
    | worker headers     | `<zeebe:taskHeaders><zeebe:header key="command" value="git"/>` | `<camunda:properties><camunda:property name="command" value="git"/>` |
    | assignee           | `<zeebe:assignmentDefinition assignee="..."/>`  | `camunda:assignee="..."`               |
    | candidate roles    | `<zeebe:assignmentDefinition candidateGroups="a,b"/>` | `camunda:candidateGroups="a,b"`  |
    | form fields        | -                                               | `<camunda:formData><camunda:formField id="approved" label="Approved" type="boolean"/>` |

    Elements are matched by their local name, whatever the prefix. A FEEL
    `=` in front of a value is dropped (`="admin"` is `admin`). The serviceTask
    attribute `implementation` names the worker too, when it is not one of
    the BPMN defaults (`##WebService`, `##unspecified`).

    XML with a DTD or entities is refused (no XXE), and so is XML over 2 MB.
    The parser (xmerl's SAX) makes no atoms of the input.
    """

    defstruct process_id: nil, name: nil, tasks: %{}

    @type form_field :: %{String.t() => String.t() | nil}

    @type task :: %{
            id: String.t(),
            kind: :service | :user,
            name: String.t() | nil,
            worker: String.t() | nil,
            retries: non_neg_integer(),
            headers: %{String.t() => String.t()},
            assignee: String.t() | nil,
            candidate_roles: [String.t()],
            form: [form_field()]
          }

    @type t :: %__MODULE__{
            process_id: String.t() | nil,
            name: String.t() | nil,
            tasks: %{String.t() => task()}
          }

    @max_bytes 2_000_000
    @default_implementations ["##WebService", "##unspecified", ""]

    @doc "The model of `xml`: `{:ok, model}` or `{:error, reason}`."
    @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
    def parse(xml) when is_binary(xml) do
        cond do
            byte_size(xml) > @max_bytes ->
                {:error, "the BPMN XML is larger than #{@max_bytes} bytes"}

            String.contains?(xml, ["<!DOCTYPE", "<!ENTITY"]) ->
                {:error, "a DTD or entities are not accepted in BPMN XML"}

            true ->
                sax(xml)
        end
    end

    @doc "The ids of the model's service tasks."
    @spec service_task_ids(t()) :: [String.t()]
    def service_task_ids(%__MODULE__{tasks: tasks}),
        do: for({id, %{kind: :service}} <- tasks, do: id)

    @doc "The task `id` of the model, or `nil`."
    @spec task(t(), String.t()) :: task() | nil
    def task(%__MODULE__{tasks: tasks}, id), do: Map.get(tasks, id)

    defp sax(xml) do
        state = %{model: %__MODULE__{}, current: nil}

        case :xmerl_sax_parser.stream(xml, event_fun: &event/3, event_state: state) do
            {:ok, %{model: %__MODULE__{process_id: id} = model}, _rest} when is_binary(id) ->
                {:ok, model}

            {:ok, _state, _rest} ->
                {:error, "no <process> with an id in the BPMN XML"}

            _error ->
                {:error, "the BPMN XML cannot be read"}
        end
    end

    @doc false
    # The SAX callback; public only because xmerl calls it.
    def event({:startElement, _uri, local_name, _qualified_name, attributes}, _location, state),
        do: start_element(List.to_string(local_name), attributes(attributes), state)

    def event({:endElement, _uri, local_name, _qualified_name}, _location, state),
        do: end_element(List.to_string(local_name), state)

    def event(_event, _location, state), do: state

    defp attributes(attributes) do
        Map.new(attributes, fn {_uri, _prefix, name, value} ->
            {List.to_string(name), List.to_string(value)}
        end)
    end

    defp start_element("process", attrs, %{model: %{process_id: nil} = model} = state),
        do: %{state | model: %{model | process_id: attrs["id"], name: attrs["name"]}}

    defp start_element("serviceTask", attrs, state) do
        worker = attrs["topic"] || implementation(attrs["implementation"])
        %{state | current: new_task(:service, attrs, worker)}
    end

    defp start_element("userTask", attrs, state) do
        task = %{
            new_task(:user, attrs, nil)
            | assignee: feel(attrs["assignee"]),
                candidate_roles: list(attrs["candidateGroups"])
        }

        %{state | current: task}
    end

    defp start_element(_name, _attrs, %{current: nil} = state), do: state

    defp start_element("taskDefinition", attrs, %{current: task} = state) do
        task = %{task | worker: feel(attrs["type"]) || task.worker}
        %{state | current: %{task | retries: retries(attrs["retries"], task.retries)}}
    end

    defp start_element(name, attrs, %{current: task} = state) when name in ["header", "property"] do
        case {attrs["key"] || attrs["name"], attrs["value"]} do
            {key, value} when is_binary(key) and is_binary(value) ->
                headers = Map.put(task.headers, key, value)
                %{state | current: %{task | headers: headers, retries: header_retries(key, value, task)}}

            _incomplete ->
                state
        end
    end

    defp start_element("assignmentDefinition", attrs, %{current: task} = state) do
        task = %{
            task
            | assignee: feel(attrs["assignee"]) || task.assignee,
                candidate_roles: list(attrs["candidateGroups"]) ++ task.candidate_roles
        }

        %{state | current: task}
    end

    defp start_element("formField", attrs, %{current: task} = state) do
        field = %{
            "id" => attrs["id"],
            "label" => attrs["label"] || attrs["id"],
            "type" => attrs["type"] || "string",
            "default" => attrs["defaultValue"]
        }

        if is_binary(field["id"]),
            do: %{state | current: %{task | form: task.form ++ [field]}},
            else: state
    end

    defp start_element(_name, _attrs, state), do: state

    defp end_element(name, %{current: %{id: id} = task, model: model} = state)
         when name in ["serviceTask", "userTask"] and is_binary(id),
         do: %{state | current: nil, model: %{model | tasks: Map.put(model.tasks, id, task)}}

    defp end_element(name, state) when name in ["serviceTask", "userTask"],
        do: %{state | current: nil}

    defp end_element(_name, state), do: state

    defp new_task(kind, attrs, worker) do
        %{
            id: attrs["id"],
            kind: kind,
            name: attrs["name"],
            worker: worker,
            retries: 0,
            headers: %{},
            assignee: nil,
            candidate_roles: [],
            form: []
        }
    end

    defp implementation(value) when value in @default_implementations, do: nil
    defp implementation(value), do: value

    # A header named retries counts where the modeler has no attribute for it (Camunda 7).
    defp header_retries("retries", value, task), do: retries(value, task.retries)
    defp header_retries(_key, _value, task), do: task.retries

    defp retries(nil, default), do: default

    defp retries(value, default) do
        case Integer.parse(String.trim(value)) do
            {retries, ""} when retries >= 0 -> retries
            _not_a_count -> default
        end
    end

    # A FEEL expression marker in front of a constant: ="admin" or =admin.
    defp feel(nil), do: nil

    defp feel(value) do
        value =
            case String.trim(value) do
                "=" <> expression -> expression |> String.trim() |> String.trim("\"")
                constant -> constant
            end

        if value == "", do: nil, else: value
    end

    defp list(nil), do: []

    defp list(value) do
        value
        |> feel()
        |> to_string()
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
    end
end
