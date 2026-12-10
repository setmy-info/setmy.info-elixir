defmodule SetmyInfo.ExampleService.Examples.Example do
    @moduledoc """
    An example record of a tenant. `tenant_id` is never taken from input: it
    is the tenant of the caller's token, set by `SetmyInfo.ExampleService.Examples`.
    """

    use Ecto.Schema

    import Ecto.Changeset

    @text_max_length 512

    schema "examples" do
        field(:tenant_id, :string)
        field(:text, :string)

        timestamps(type: :utc_datetime)
    end

    @type t :: %__MODULE__{}

    @doc "Casts and validates the fields a caller may set: `text`, 1 to 512 characters."
    @spec changeset(t(), map()) :: Ecto.Changeset.t()
    def changeset(example, attrs) do
        example
        |> cast(attrs, [:text])
        |> validate_required([:text])
        |> validate_length(:text, max: @text_max_length)
    end

    @doc "The JSON view of an example, the REST API's representation."
    @spec to_view(t()) :: map()
    def to_view(%__MODULE__{} = example) do
        %{
            id: example.id,
            text: example.text,
            insertedAt: example.inserted_at && DateTime.to_iso8601(example.inserted_at)
        }
    end
end
