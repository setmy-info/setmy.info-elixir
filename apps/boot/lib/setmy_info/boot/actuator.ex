defmodule SetmyInfo.Boot.Actuator do
    @moduledoc """
    Spring Boot Actuator's public endpoints, for load balancers, Kubernetes
    probes and monitoring, without a token:

    | Path                         | Answer                                                   |
    |------------------------------|----------------------------------------------------------|
    | `/actuator/health`           | `{"status":"UP","components":{"db":{"status":"UP"}}}`, 503 and `DOWN` when a check fails |
    | `/actuator/health/liveness`  | `{"status":"UP"}` while the service answers at all       |
    | `/actuator/health/readiness` | as `/actuator/health`: ready when every check is `UP`    |
    | `/actuator/info`             | application name and version, git, profiles, Elixir, OTP |

        require SetmyInfo.Boot.Actuator

        forward "/actuator",
            to: SetmyInfo.Boot.Actuator,
            init_opts: [
                otp_app: :my_service,
                git: SetmyInfo.Boot.Actuator.git(),
                checks: [db: {MyService.Repo, :health, []}]
            ]

    `git/0` captures the branch and commit when the service is compiled, as
    Spring Boot's `git.properties`; `info` shows it as Spring's simple mode:
    `"git": {"branch": "master", "commit": {"id": "d9f98bc", "time": "..."}}`.

    A check is `{module, function, args}` returning `:ok` when healthy. Its
    error is never shown, only `DOWN`: details are in the service's log.
    """

    @behaviour Plug

    alias SetmyInfo.Boot.Configuration
    alias SetmyInfo.Boot.Web

    @impl Plug
    def init(opts) do
        %{
            app: Keyword.fetch!(opts, :otp_app),
            checks: Keyword.get(opts, :checks, []),
            git: Keyword.get(opts, :git, %{})
        }
    end

    @impl Plug
    def call(%Plug.Conn{method: "GET", path_info: ["health"]} = conn, opts),
        do: health(conn, opts.checks)

    def call(%Plug.Conn{method: "GET", path_info: ["health", "liveness"]} = conn, _opts),
        do: Web.json(conn, 200, %{status: "UP"})

    def call(%Plug.Conn{method: "GET", path_info: ["health", "readiness"]} = conn, opts),
        do: health(conn, opts.checks)

    def call(%Plug.Conn{method: "GET", path_info: ["info"]} = conn, opts),
        do: Web.json(conn, 200, info(opts.app, opts.git))

    def call(conn, _opts), do: Web.json(conn, 404, %{error: "not_found"})

    @doc "The status of every check, `%{name => \"UP\" | \"DOWN\"}`."
    @spec statuses(keyword()) :: %{atom() => String.t()}
    def statuses(checks) do
        Map.new(checks, fn {name, {module, function, args}} ->
            {name, if(apply(module, function, args) == :ok, do: "UP", else: "DOWN")}
        end)
    end

    @doc """
    The git branch and commit of the code being compiled, as a literal: call
    it in the service's router, so the values are the service's build. `%{}`
    without git or outside a repository (a Hex package build).
    """
    defmacro git, do: Macro.escape(git_info())

    @doc """
    The git branch and commit of the working directory, now:
    `%{branch: ..., commit: %{id: <7 characters>, time: <ISO 8601>}}`, or `%{}`.
    A detached HEAD (CI) takes the branch from `BRANCH_NAME` or `GIT_BRANCH`.
    """
    @spec git_info() :: map()
    def git_info do
        with {:ok, id} <- git(["rev-parse", "--short=7", "HEAD"]),
             {:ok, time} <- git(["log", "-1", "--format=%cI"]),
             {:ok, branch} <- git(["rev-parse", "--abbrev-ref", "HEAD"]) do
            %{branch: branch(branch), commit: %{id: id, time: time}}
        else
            _no_git -> %{}
        end
    end

    defp git(args) do
        case System.cmd("git", args, stderr_to_stdout: true) do
            {output, 0} -> {:ok, String.trim(output)}
            _failed -> :error
        end
    rescue
        _no_git_command -> :error
    end

    defp branch("HEAD"), do: System.get_env("BRANCH_NAME") || System.get_env("GIT_BRANCH") || "HEAD"
    defp branch(branch), do: branch

    @doc "The `/actuator/info` body of `app`, with `git` as `git/0` captured it."
    @spec info(atom(), map()) :: map()
    def info(app, git \\ %{}) do
        config = Configuration.loaded!(app)

        %{
            git: git,
            app: %{
                name: Configuration.get(app, "application.name", Atom.to_string(app)),
                version: to_string(Application.spec(app, :vsn) || "")
            },
            profiles: config.profiles_list || [],
            runtime: %{elixir: System.version(), otp: System.otp_release()}
        }
    end

    defp health(conn, checks) do
        statuses = statuses(checks)
        up? = Enum.all?(statuses, fn {_name, status} -> status == "UP" end)
        components = Map.new(statuses, fn {name, status} -> {name, %{status: status}} end)

        Web.json(conn, if(up?, do: 200, else: 503), %{
            status: if(up?, do: "UP", else: "DOWN"),
            components: components
        })
    end
end
