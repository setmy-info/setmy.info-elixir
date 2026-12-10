# The integration and e2e tiers make real HTTP requests with :httpc, which
# needs :inets running; it is not started by default.
{:ok, _} = Application.ensure_all_started(:inets)

# Tokens and HTTP calls shared by the tiers. A `.exs` required from here rather
# than compiled as test-only code: the compiled app never depends on it.
Code.require_file("support/client.exs", __DIR__)

# Test tiers are tags, not paths: a bare `mix test` runs the unit tier only,
# and `mix test.integration` / `mix test.e2e` / `mix test.all` opt the slower
# tiers back in.
# JUnit XML beside the console output, one file per app under reports/junit/
# (config/test.exs) - what Jenkins' junit step reads.
ExUnit.configure(formatters: [JUnitFormatter, ExUnit.CLIFormatter])

ExUnit.start(exclude: [:integration, :e2e])
