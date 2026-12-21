defmodule SetmyInfo.Bpmn.Config do
    @moduledoc """
    The settings of the engine, set once at start by the service (normally by
    `SetmyInfo.BpmnStarter` from the service's `smi.bpmn` YAML) and read
    anywhere. Kept in `:persistent_term`.

    | Field                  | Meaning                                                  | Default |
    |------------------------|----------------------------------------------------------|---------|
    | `repo`                 | the `Ecto.Repo` of the `bpmn_*` tables (PostgreSQL)      | required |
    | `definitions_path`     | a directory of `*.bpmn` files deployed at start, for every tenant | `nil` |
    | `max_running_steps`    | worker steps running at once; more wait as `pending`     | `50` |
    | `retry_backoff`        | ms before a failed step is tried again                   | `10_000` |
    | `max_variables_bytes`  | the JSON size limit of an instance's variables           | `1_000_000` |
    | `workers`              | worker type => module, over the built-in ones            | `%{}` |
    | `cli_allowed_commands` | commands the CLI workers may run; `"smi-*"` is a prefix  | `[]`: none |
    | `cli_api_definitions`  | may definitions deployed over the API run commands?      | `false` |
    | `cli_timeout`          | ms, the default timeout of a command                     | `60_000` |
    | `node`                 | the name written to the steps this node runs             | `node()` |
    """

    defstruct repo: nil,
              definitions_path: nil,
              max_running_steps: 50,
              retry_backoff: 10_000,
              max_variables_bytes: 1_000_000,
              workers: %{},
              cli_allowed_commands: [],
              cli_api_definitions: false,
              cli_timeout: 60_000,
              node: nil

    @type t :: %__MODULE__{
            repo: module() | nil,
            definitions_path: Path.t() | nil,
            max_running_steps: pos_integer(),
            retry_backoff: non_neg_integer(),
            max_variables_bytes: pos_integer(),
            workers: %{optional(String.t()) => module()},
            cli_allowed_commands: [String.t()],
            cli_api_definitions: boolean(),
            cli_timeout: pos_integer(),
            node: String.t() | nil
          }

    @doc "Keeps `config` (a struct or its fields) as the engine's settings; `repo` is required."
    @spec put(t() | keyword()) :: t()
    def put(%__MODULE__{repo: repo} = config) when is_atom(repo) and not is_nil(repo) do
        config = %{config | node: config.node || Atom.to_string(node())}
        :persistent_term.put(__MODULE__, config)
        config
    end

    def put(fields) when is_list(fields), do: __MODULE__ |> struct!(fields) |> put()

    def put(%__MODULE__{}), do: raise(ArgumentError, "the BPMN engine needs a repo")

    @doc "The settings. Raises when `put/1` has not run."
    @spec get() :: t()
    def get do
        case :persistent_term.get(__MODULE__, nil) do
            nil -> raise ArgumentError, "the BPMN engine is not configured, see SetmyInfo.Bpmn.Config"
            config -> config
        end
    end

    @doc "The repository of the `bpmn_*` tables."
    @spec repo() :: module()
    def repo, do: get().repo
end
