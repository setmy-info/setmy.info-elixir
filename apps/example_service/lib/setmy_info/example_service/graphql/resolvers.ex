defmodule SetmyInfo.ExampleService.GraphQL.Resolvers do
    @moduledoc """
    Resolvers of `SetmyInfo.ExampleService.GraphQL.Schema`. The principal is
    in the Absinthe context, put there by the router from the token; every
    resolver checks the roles and works inside the principal's tenant.
    """

    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Web
    alias SetmyInfo.ExampleService.Examples

    @readers ["user", "admin"]
    @writers ["admin"]

    @doc "Resolves `examples`."
    @spec examples(term(), map(), Absinthe.Resolution.t()) :: {:ok, list()} | {:error, String.t()}
    def examples(_parent, _args, resolution) do
        with {:ok, tenant_id} <- tenant(resolution, @readers) do
            {:ok, Examples.list(tenant_id)}
        end
    end

    @doc "Resolves `example(id:)`; `null` when the tenant has no such example."
    @spec example(term(), map(), Absinthe.Resolution.t()) :: {:ok, term()} | {:error, String.t()}
    def example(_parent, %{id: id}, resolution) do
        with {:ok, tenant_id} <- tenant(resolution, @readers) do
            {:ok, Examples.get(tenant_id, id)}
        end
    end

    @doc "Resolves `createExample(text:)`."
    @spec create_example(term(), map(), Absinthe.Resolution.t()) :: {:ok, term()} | {:error, term()}
    def create_example(_parent, args, resolution) do
        with {:ok, tenant_id} <- tenant(resolution, @writers) do
            case Examples.create(tenant_id, args) do
                {:ok, example} -> {:ok, example}
                {:error, changeset} -> {:error, messages(changeset)}
            end
        end
    end

    defp tenant(%{context: context}, roles) do
        case Principal.authorize(context[:principal], roles) do
            {:ok, %Principal{tenant_id: nil}} -> {:error, "no_tenant"}
            {:ok, %Principal{tenant_id: tenant_id}} -> {:ok, tenant_id}
            {:error, reason} -> {:error, Atom.to_string(reason)}
        end
    end

    defp messages(changeset) do
        for {field, messages} <- Web.changeset_errors(changeset),
            message <- messages,
            do: "#{field} #{message}"
    end
end
