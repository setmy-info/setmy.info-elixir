# Test tiers are tags, not paths: a bare `mix test` runs the unit tier only,
# and `mix test.integration` / `mix test.e2e` / `mix test.all` opt the slower
# tiers back in. The integration tier runs real processes (the shell scripts in
# test/resources/sh/); those tests are tagged :unix and skipped on Windows.
# JUnit XML beside the console output, one file per app under reports/junit/
# (config/test.exs) - what Jenkins' junit step reads.
ExUnit.configure(formatters: [JUnitFormatter, ExUnit.CLIFormatter])

unix_only = if match?({:win32, _}, :os.type()), do: [:unix], else: []

# The log of a passing test stays out of the output, a failing one shows it.
ExUnit.start(exclude: [:integration, :e2e] ++ unix_only, capture_log: true)
