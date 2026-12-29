import Config

config :logger, :console,
    format: "$date $time [$level] [$node] $metadata- $message\n",
    metadata: [:pid, :module, :function, :line]

# Keep this app list in sync with config/test.exs, config/runtime.exs and
# mix.exs' @deployable_apps - config files cannot share it programmatically.
# One config tree for the whole umbrella (Mix convention), namespaced per app via
# `config :app_name, ...` rather than each app carrying its own config/ directory.
# The ports are the services' own configuration, smi.server.port of their application.yaml.

# HTTP edge settings of every service's endpoint (ADR-0046), read by
# SetmyInfo.Commons.Web.Endpoint; its moduledoc lists every key and default.
# Plain HTTP on localhost: the bind address and HTTPS are switched at start, in
# config/runtime.exs, from the environment of the machine.
apps = [
    :example_service,
    :bpmn_service
]

for app <- apps do
    config app,
        bind: "127.0.0.1",
        scheme: :http,
        protocol_options: [idle_timeout: 30_000, request_timeout: 10_000, max_keepalive: 100],
        max_connections: 1024
end

# The BPMN engine (apps/bpmn) keeps Rodar's process snapshots in its own bpmn_snapshots
# table; bpmn_starter sets the same at start, this is for Rodar's own start before it.
config :rodar, :persistence,
    adapter: SetmyInfo.Bpmn.Persistence.SnapshotStore,
    auto_dehydrate: true

import_config "#{config_env()}.exs"
