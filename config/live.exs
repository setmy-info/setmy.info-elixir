import Config

config :logger,
    level: :info,
    utc_log: true

config :logger, :console,
    format: "$date $timeZ [$level] [$node] $metadata- $message\n",
    metadata: [:pid, :module, :request_id]

# Installed (rpm/), the apps are not a release and this file, through
# config.exs, becomes their sys.config: no app serves unless the script that
# starts it says so (`-<app> serve true`, the start script of src/main/sh/bin).
# A release of one app still serves it (config/runtime.exs).
{apps, _binding} = Code.eval_file("apps.exs", __DIR__)

for app <- apps[:deployable] do
    config app, serve: false
end
