defmodule SetmyInfo.ExampleService.Repo do
    @moduledoc """
    The service's database: PostgreSQL or SQLite by the profile's
    `smi.datasource.adapter`, see `SetmyInfo.Boot.Repo`.
    """

    use SetmyInfo.Boot.Repo, otp_app: :example_service
end
