import Config

config :logger, :console,
    format: "$date $time [$level] [$node] $metadata- $message\n",
    metadata: [:pid, :module, :function, :line]

# Keep this app list in sync with config/test.exs, config/runtime.exs and
# mix.exs' @deployable_apps - config files cannot share it programmatically.
# Each demo app's HTTP endpoint port, read by its own supervision tree
# (`SetmyInfo.DemoModule*.Application`). One config tree for the whole
# umbrella (Mix convention), namespaced per app via `config :app_name, ...`
# rather than each app carrying its own config/ directory.
config :demo_module_a, port: 48101
config :demo_module_b, port: 48111
config :demo_module_c, port: 48121
config :demo_module_d, port: 48131

# HTTP edge settings of every demo app's endpoint (ADR-0046), read by
# SetmyInfo.Commons.Web.Endpoint; its moduledoc lists every key and default.
# Plain HTTP on localhost: the bind address and HTTPS are switched at start, in
# config/runtime.exs, from the environment of the machine.
for app <- [:demo_module_a, :demo_module_b, :demo_module_c, :demo_module_d] do
    config app,
        bind: "127.0.0.1",
        scheme: :http,
        protocol_options: [idle_timeout: 30_000, request_timeout: 10_000, max_keepalive: 100],
        max_connections: 1024
end

# ExCoveralls reads coveralls.json from the current working directory, which
# during umbrella recursion is each app's own directory. Point it at the single
# file at the umbrella root instead of keeping five copies in sync.
config :excoveralls, config_file: Path.expand("../coveralls.json", __DIR__)

import_config "#{config_env()}.exs"
