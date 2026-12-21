defmodule SetmyInfo.BpmnStarter.Repo.Migrations.CreateBpmnTables do
    use Ecto.Migration

    # The tables of the BPMN engine (apps/bpmn), all prefixed bpmn_. PostgreSQL:
    # jsonb maps, text arrays and a GIN index for the tasklist's role match.
    def change do
        create table(:bpmn_definitions) do
            # NULL: shared by every tenant (the service's own files).
            add(:tenant_id, :string)
            add(:key, :string, null: false)
            add(:name, :string)
            add(:version, :integer, null: false)
            add(:xml, :text, null: false)
            add(:checksum, :string, size: 64, null: false)
            add(:source, :string, null: false)
            add(:deployed_by, :string)

            timestamps(type: :utc_datetime_usec, updated_at: false)
        end

        create(unique_index(:bpmn_definitions, [:tenant_id, :key, :version], nulls_distinct: false))

        create table(:bpmn_instances, primary_key: false) do
            add(:id, :binary_id, primary_key: true)
            add(:tenant_id, :string, null: false)
            add(:definition_id, references(:bpmn_definitions, on_delete: :restrict), null: false)
            add(:definition_key, :string, null: false)
            add(:definition_version, :integer, null: false)
            add(:business_key, :string)
            add(:status, :string, null: false)
            add(:engine_id, :string)
            add(:variables, :map, null: false, default: fragment("'{}'::jsonb"))
            add(:error, :text)
            add(:started_by, :string)
            add(:started_at, :utc_datetime_usec, null: false)
            add(:ended_at, :utc_datetime_usec)

            timestamps(type: :utc_datetime_usec)
        end

        create(index(:bpmn_instances, [:tenant_id, :status]))
        create(index(:bpmn_instances, [:tenant_id, :started_by]))
        create(index(:bpmn_instances, [:status]))

        create table(:bpmn_steps) do
            add(:instance_id, references(:bpmn_instances, type: :binary_id, on_delete: :delete_all),
                null: false
            )

            add(:tenant_id, :string, null: false)
            add(:element_id, :string, null: false)
            add(:name, :string)
            add(:worker, :string)
            add(:status, :string, null: false)
            add(:attempt, :integer, null: false, default: 0)
            add(:retries, :integer, null: false, default: 0)
            add(:input, :map)
            add(:output, :map)
            add(:error, :text)
            add(:node, :string)
            add(:available_at, :utc_datetime_usec)
            add(:started_at, :utc_datetime_usec)
            add(:ended_at, :utc_datetime_usec)

            timestamps(type: :utc_datetime_usec)
        end

        create(index(:bpmn_steps, [:instance_id, :element_id]))
        create(index(:bpmn_steps, [:status, :node]))

        create table(:bpmn_tasks, primary_key: false) do
            add(:id, :binary_id, primary_key: true)

            add(:instance_id, references(:bpmn_instances, type: :binary_id, on_delete: :delete_all),
                null: false
            )

            add(:tenant_id, :string, null: false)
            add(:element_id, :string, null: false)
            add(:name, :string)
            add(:assignee, :string)
            add(:candidate_roles, {:array, :string}, null: false, default: fragment("'{}'"))
            add(:form, {:array, :map}, null: false, default: fragment("'{}'"))
            add(:status, :string, null: false)
            add(:variables, :map)
            add(:completed_by, :string)
            add(:completed_at, :utc_datetime_usec)

            timestamps(type: :utc_datetime_usec)
        end

        create(index(:bpmn_tasks, [:tenant_id, :status]))
        create(index(:bpmn_tasks, [:tenant_id, :assignee]))
        create(index(:bpmn_tasks, [:instance_id]))
        create(index(:bpmn_tasks, [:candidate_roles], using: :gin))

        create table(:bpmn_snapshots, primary_key: false) do
            add(:engine_id, :string, primary_key: true)
            add(:data, :binary, null: false)

            timestamps(type: :utc_datetime_usec)
        end
    end
end
