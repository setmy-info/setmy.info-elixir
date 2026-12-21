defmodule SetmyInfo.Boot.Lifecycle.Plug do
    @moduledoc """
    REST endpoints of `SetmyInfo.Boot.Lifecycle`, for an operator (a page or
    a script) to prepare the service for a stop in advance:

    | Method | Path                 | Answer                                      |
    |--------|----------------------|---------------------------------------------|
    | GET    | `/`                  | `{"phase": "running", "since": ..., "reason": ..., "participants": {...}}` |
    | POST   | `/prepare-shutdown`  | 200 and the status; body `{"reason": "..."}` optional |
    | POST   | `/cancel-shutdown`   | 200 and the status                          |
    | POST   | `/shutdown`          | 202, then the service stops (drained) - when `smi.lifecycle.shutdownEndpoint.enabled` |

    A stopped service is started again by whatever runs it (Kubernetes,
    systemd); `/shutdown` is a restart there. 409 once the service is
    stopping. Every call needs a token with one of `smi.lifecycle.roles`
    (default `admin`); the lifecycle is the whole service's, not a tenant's.

        forward "/api/lifecycle",
            to: SetmyInfo.Boot.Lifecycle.Plug,
            init_opts: [otp_app: :my_service]

    Mount it after `SetmyInfo.Boot.Security.Authentication` and `Plug.Parsers`.
    """

    @behaviour Plug

    import SetmyInfo.Boot.Web, only: [authorized: 3, json: 3]

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Lifecycle

    # Long enough for the 202 to leave before the VM starts to stop.
    @stop_delay 500

    @impl Plug
    def init(opts), do: Keyword.fetch!(opts, :otp_app)

    @impl Plug
    def call(conn, app) do
        authorized(conn, roles(app), fn _principal -> route(conn, app) end)
    end

    @doc "The roles that may use the endpoints: `smi.lifecycle.roles`, default `[\"admin\"]`."
    @spec roles(atom()) :: [String.t()]
    def roles(app) do
        case Configuration.get(app, "smi.lifecycle.roles", ["admin"]) do
            roles when is_list(roles) and roles != [] -> Enum.filter(roles, &is_binary/1)
            _not_a_list -> ["admin"]
        end
    end

    @doc "`status` of `SetmyInfo.Boot.Lifecycle.status/0` as JSON-ready map."
    @spec view(map()) :: map()
    def view(status) do
        %{
            phase: Atom.to_string(status.phase),
            accepting: status.phase == :running,
            since: DateTime.to_iso8601(status.since),
            reason: status.reason,
            participants: status.participants
        }
    end

    defp route(%Plug.Conn{method: "GET", path_info: []} = conn, _app), do: status(conn, 200)

    defp route(%Plug.Conn{method: "POST", path_info: ["prepare-shutdown"]} = conn, _app) do
        reason =
            case conn.body_params do
                %{"reason" => reason} when is_binary(reason) -> String.slice(reason, 0, 200)
                _no_reason -> ""
            end

        answer(conn, Lifecycle.prepare_shutdown(reason))
    end

    defp route(%Plug.Conn{method: "POST", path_info: ["cancel-shutdown"]} = conn, _app),
        do: answer(conn, Lifecycle.cancel_shutdown())

    defp route(%Plug.Conn{method: "POST", path_info: ["shutdown"]} = conn, app) do
        if Configuration.get(app, "smi.lifecycle.shutdownEndpoint.enabled", false) == true do
            # Prepared now, so nothing new starts while the 202 is on its way; the stop
            # itself drains through the supervisor, as for SIGTERM.
            _prepared = Lifecycle.prepare_shutdown("shutdown requested over REST")
            {:ok, _pid} = Task.start(fn -> stop_later() end)
            status(conn, 202)
        else
            json(conn, 404, %{error: "not_found"})
        end
    end

    defp route(conn, _app), do: json(conn, 404, %{error: "not_found"})

    defp answer(conn, :ok), do: status(conn, 200)
    defp answer(conn, {:error, :stopping}), do: json(conn, 409, %{error: "stopping"})

    defp status(conn, code), do: json(conn, code, view(Lifecycle.status()))

    defp stop_later do
        Process.sleep(@stop_delay)
        System.stop(0)
    end
end
