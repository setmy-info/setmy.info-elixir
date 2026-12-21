defmodule SetmyInfo.Bpmn.Deployments do
    @moduledoc """
    Deploys BPMN definitions and registers them with the engine.

    `deploy/4` reads the XML twice - for the model (`SetmyInfo.Bpmn.Model`)
    and with Rodar, so a file the engine cannot run is refused at deploy
    and not at the first start - and stores it as the next version of its
    key, unless the newest version is the same XML. Each version is
    registered with the engine under its own key (`engine_key/1`), so
    tenants with the same process id and the versions of one process never
    mix; a definition is registered on its first use after a start.
    """

    require Logger

    alias SetmyInfo.Bpmn.Definitions
    alias SetmyInfo.Bpmn.Engine
    alias SetmyInfo.Bpmn.Model
    alias SetmyInfo.Bpmn.Schema.Definition

    @doc """
    Deploys `xml` for `tenant_id` (`nil`: shared by every tenant) from
    `source` (`:file` or `:api`): `{:ok, definition, :created}`,
    `{:ok, definition, :unchanged}` when the newest version is the same XML,
    or `{:error, reason}`.
    """
    @spec deploy(String.t(), String.t() | nil, :file | :api, String.t() | nil) ::
            {:ok, Definition.t(), :created | :unchanged} | {:error, String.t()}
    def deploy(xml, tenant_id, source, deployed_by \\ nil) when is_binary(xml) do
        with {:ok, model} <- Model.parse(xml),
             {:ok, _process} <- Engine.parse(xml, Model.service_task_ids(model)) do
            checksum = :sha256 |> :crypto.hash(xml) |> Base.encode16(case: :lower)

            case Definitions.latest(tenant_id, model.process_id) do
                %Definition{checksum: ^checksum} = definition ->
                    {:ok, definition, :unchanged}

                latest ->
                    insert(xml, model, tenant_id, source, deployed_by, checksum, latest)
            end
        end
    end

    @doc """
    Deploys every `*.bpmn` file of `directory` as shared definitions
    (`source: :file`); a file that cannot be deployed is logged and skipped.
    Returns the definitions deployed or unchanged.
    """
    @spec deploy_directory(Path.t() | nil) :: [Definition.t()]
    def deploy_directory(nil), do: []

    def deploy_directory(directory) do
        directory
        |> Path.join("*.bpmn")
        |> Path.wildcard()
        |> Enum.sort()
        |> Enum.flat_map(&deploy_file/1)
    end

    @doc "The engine's key of the definition `id`."
    @spec engine_key(integer()) :: String.t()
    def engine_key(id), do: "bpmn-definition-#{id}"

    @doc "Registers the definition `id` with the engine unless it is already: `:ok` or `{:error, reason}`."
    @spec ensure_registered(integer()) :: :ok | {:error, String.t()}
    def ensure_registered(id) do
        if :persistent_term.get({__MODULE__, id}, false), do: :ok, else: register(id)
    end

    defp register(id) do
        with %Definition{} = definition <- Definitions.get(id),
             {:ok, model} <- Model.parse(definition.xml),
             {:ok, process} <- Engine.parse(definition.xml, Model.service_task_ids(model)) do
            :ok = Engine.register(engine_key(id), process)
            Definitions.put_model(definition, model)
            :persistent_term.put({__MODULE__, id}, true)
        else
            nil -> {:error, "no BPMN definition #{id}"}
            {:error, reason} -> {:error, reason}
        end
    end

    defp insert(xml, model, tenant_id, source, deployed_by, checksum, latest) do
        definition = %Definition{
            tenant_id: tenant_id,
            key: model.process_id,
            name: model.name,
            version: if(latest, do: latest.version + 1, else: 1),
            xml: xml,
            checksum: checksum,
            source: source,
            deployed_by: deployed_by
        }

        case Definitions.insert(definition) do
            {:ok, definition} ->
                Logger.info("BPMN #{definition.key} version #{definition.version} deployed")
                {:ok, definition, :created}

            {:error, _changeset} ->
                {:error, "#{model.process_id} was deployed at the same time; deploy again"}
        end
    end

    defp deploy_file(path) do
        case deploy(File.read!(path), nil, :file) do
            {:ok, definition, _created_or_unchanged} ->
                [definition]

            {:error, reason} ->
                Logger.error("BPMN #{path} not deployed: #{reason}")
                []
        end
    end
end
