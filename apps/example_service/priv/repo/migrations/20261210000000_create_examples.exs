defmodule SetmyInfo.ExampleService.Repo.Migrations.CreateExamples do
    use Ecto.Migration

    def change do
        create table(:examples) do
            add(:tenant_id, :string, null: false)
            add(:text, :string, size: 512, null: false)

            timestamps(type: :utc_datetime)
        end

        create(index(:examples, [:tenant_id]))
    end
end
