# The shared data of the tests (java-jwt-models' Data), and its services
# registered once for the whole run.
Code.require_file("support/data.exs", __DIR__)
SetmyInfo.Jwt.Data.register_services!()

# Test tiers are tags, not paths: a bare `mix test` runs the unit tier only.
# Key files on disk are the integration tier (test/integration/).
ExUnit.configure(formatters: [JUnitFormatter, ExUnit.CLIFormatter])

# The log of a passing test stays out of the output, a failing one shows it.
ExUnit.start(exclude: [:integration, :e2e], capture_log: true)
