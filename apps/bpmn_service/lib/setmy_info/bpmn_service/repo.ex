defmodule SetmyInfo.BpmnService.Repo do
    @moduledoc """
    The service's database, PostgreSQL (`smi.datasource`), see
    `SetmyInfo.Boot.Repo`. It holds the engine's `bpmn_*` tables
    (`SetmyInfo.BpmnStarter.migrations_path/0`).
    """

    use SetmyInfo.Boot.Repo, otp_app: :bpmn_service
end
