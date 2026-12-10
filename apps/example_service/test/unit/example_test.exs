defmodule SetmyInfo.ExampleService.Examples.ExampleTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.ExampleService.Examples.Example

    describe "changeset/2" do
        test "accepts a text and never a tenant from input" do
            changeset =
                Example.changeset(%Example{tenant_id: "t1"}, %{"text" => "Tere", "tenant_id" => "t2"})

            assert changeset.valid?
            assert Ecto.Changeset.get_field(changeset, :text) == "Tere"
            assert Ecto.Changeset.get_field(changeset, :tenant_id) == "t1"
        end

        test "requires a text of at most 512 characters" do
            refute Example.changeset(%Example{}, %{}).valid?
            refute Example.changeset(%Example{}, %{"text" => ""}).valid?
            refute Example.changeset(%Example{}, %{"text" => String.duplicate("x", 513)}).valid?
            assert Example.changeset(%Example{}, %{"text" => String.duplicate("x", 512)}).valid?
        end
    end

    describe "to_view/1" do
        test "is the REST representation, camelCase and ISO 8601" do
            example = %Example{
                id: 7,
                tenant_id: "t1",
                text: "Tere",
                inserted_at: ~U[2026-12-10 08:00:00Z]
            }

            assert Example.to_view(example) == %{
                     id: 7,
                     text: "Tere",
                     insertedAt: "2026-12-10T08:00:00Z"
                   }
        end

        test "an example not stored yet has no time" do
            assert Example.to_view(%Example{text: "Tere"}).insertedAt == nil
        end
    end
end
