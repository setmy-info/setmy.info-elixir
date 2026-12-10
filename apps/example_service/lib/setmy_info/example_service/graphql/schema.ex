defmodule SetmyInfo.ExampleService.GraphQL.Schema do
    @moduledoc """
    The GraphQL API at `/graphql` (Absinthe), over the same service layer as
    the REST API and with the same roles: `user` or `admin` read, `admin`
    writes. Field names are camelCase on the wire (`insertedAt`,
    `createExample`).

        query { examples { id text insertedAt } }
        mutation { createExample(text: "Hello") { id } }
    """

    use Absinthe.Schema

    import_types(Absinthe.Type.Custom)

    alias SetmyInfo.ExampleService.GraphQL.Resolvers

    object :example do
        field(:id, non_null(:id))
        field(:text, non_null(:string))
        field(:inserted_at, :datetime)
    end

    query do
        @desc "The caller's tenant's examples."
        field :examples, non_null(list_of(non_null(:example))) do
            resolve(&Resolvers.examples/3)
        end

        @desc "One example of the caller's tenant."
        field :example, :example do
            arg(:id, non_null(:id))
            resolve(&Resolvers.example/3)
        end
    end

    mutation do
        @desc "Creates an example in the caller's tenant."
        field :create_example, :example do
            arg(:text, non_null(:string))
            resolve(&Resolvers.create_example/3)
        end
    end
end
