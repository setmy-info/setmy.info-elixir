import Config

log_level =
    case System.get_env("SETMY_INFO_LOG_LEVEL", "info") |> String.downcase() do
        "debug" -> :debug
        "info" -> :info
        "warning" -> :warning
        "error" -> :error
        _ -> :info
    end

if config_env() in [:live, :prelive] do
    config :logger, level: log_level
end

# Inside an OTP release only the release's OWN app serves HTTP. A service that
# depends on another one also starts it (Mix will not let a :permanent app's deps be
# merely loaded), but there it is a library, and a second copy of its endpoint next to
# its own release fails with :eaddrinuse. Under Mix RELEASE_NAME is unset: every app
# serves in dev (`iex -S mix`), none under `mix test` (config/test.exs).
# The app list is copied beside this file into a release (umbrella.exs) and into the
# installed config/ (rpm/Makefile).
{apps, _binding} = Code.eval_file("apps.exs", __DIR__)

if release = System.get_env("RELEASE_NAME") do
    for app <- apps[:deployable] do
        config app, serve: Atom.to_string(app) == release
    end
end

# Logs in Spring Boot's console layout, as the Java services do: in every release
# (each has commons) and under Mix in dev (`mix run`, `iex -S mix`) when commons is
# compiled. Tests keep the default format; executor alone has no commons.
if System.get_env("RELEASE_NAME") ||
     (config_env() == :dev and Code.ensure_loaded?(SetmyInfo.Commons.Logging.Formatter)) do
    config :logger, utc_log: true

    config :logger, :default_formatter,
        format: {SetmyInfo.Commons.Logging.Formatter, :format},
        metadata: [:application, :mfa, :pid, :request_id]
end

# HTTP edge settings from the environment of the machine (ADR-0046). Under Mix
# and in releases this file runs by itself; the installed apps run it from
# the start script. Defaults are in config/config.exs.
endpoint_apps = apps[:deployable]

# Address the endpoints listen on: 127.0.0.1 unless SETMY_INFO_HTTP_BIND says
# otherwise, "0.0.0.0" (or "::") to be reachable from other machines.
if bind = System.get_env("SETMY_INFO_HTTP_BIND") do
    for app <- endpoint_apps do
        config app, bind: bind
    end
end

# HTTPS - prepared, off: everything serves plain HTTP. To serve TLS instead:
#
#   1. uncomment the block below;
#   2. set SETMY_INFO_TLS_CERTFILE and SETMY_INFO_TLS_KEYFILE (and, for a chain,
#      SETMY_INFO_TLS_CACERTFILE) - installed, in machine.env or local.env, where
#      the lines are prepared too. The files must be readable by the service user
#      (microservice).
#
# Then every endpoint serves only TLS 1.3/1.2 on its usual port and sends HSTS
# (SetmyInfo.Commons.Web.Endpoint, SetmyInfo.Commons.Web.SecurityHeaders). A
# missing variable or file stops the start instead of falling back to HTTP. The
# integration and e2e tiers call http://: leave the block commented in the
# repository, or set no certificate variables where tests run.
#
# if certfile = System.get_env("SETMY_INFO_TLS_CERTFILE") do
#     tls =
#         [
#             certfile: certfile,
#             keyfile: System.fetch_env!("SETMY_INFO_TLS_KEYFILE"),
#             cacertfile: System.get_env("SETMY_INFO_TLS_CACERTFILE")
#         ]
#         |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
#
#     for app <- endpoint_apps do
#         config app, scheme: :https, tls: tls
#     end
# end
