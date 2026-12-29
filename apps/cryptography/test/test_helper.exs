# AES-256-GCM envelope helpers for the key hierarchy tests. A `.exs` required
# from here rather than compiled as test-only code: the compiled app and the
# Hex package never depend on it.
Code.require_file("support/envelope.exs", __DIR__)

# Test tiers are tags, not paths: a bare `mix test` runs the unit tier only,
# and `mix test.integration` / `mix test.e2e` / `mix test.all` opt the slower
# tiers back in. The unit tier is pure computation; writing key files touches
# the file system, so that is integration tier (test/integration/).
# JUnit XML beside the console output, one file per app under reports/junit/
# (config/test.exs) - what Jenkins' junit step reads.
ExUnit.configure(formatters: [JUnitFormatter, ExUnit.CLIFormatter])

# The log of a passing test stays out of the output, a failing one shows it.
ExUnit.start(exclude: [:integration, :e2e], capture_log: true)
