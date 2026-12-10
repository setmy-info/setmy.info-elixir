defmodule SetmyInfo.ExampleService.Examples do
    @moduledoc """
    The examples of a tenant - the service layer between the REST and GraphQL
    APIs and the database. Every function takes the tenant first and never
    reads or writes another tenant's rows.
    """

    import Ecto.Query

    alias SetmyInfo.ExampleService.Examples.Example
    alias SetmyInfo.ExampleService.Repo

    @doc "The tenant's examples, oldest first."
    @spec list(String.t()) :: [Example.t()]
    def list(tenant_id) do
        Example
        |> where([example], example.tenant_id == ^tenant_id)
        |> order_by([example], asc: example.id)
        |> Repo.all()
    end

    @doc "The tenant's example with `id` (an integer or its text), or `nil`."
    @spec get(String.t(), integer() | String.t()) :: Example.t() | nil
    def get(tenant_id, id) when is_integer(id),
        do: Repo.get_by(Example, id: id, tenant_id: tenant_id)

    def get(tenant_id, id) when is_binary(id) do
        case Integer.parse(id) do
            {integer, ""} -> get(tenant_id, integer)
            _not_an_id -> nil
        end
    end

    @doc "Creates an example of the tenant from `attrs` (`text`)."
    @spec create(String.t(), map()) :: {:ok, Example.t()} | {:error, Ecto.Changeset.t()}
    def create(tenant_id, attrs) do
        %Example{tenant_id: tenant_id}
        |> Example.changeset(attrs)
        |> Repo.insert()
    end
end
