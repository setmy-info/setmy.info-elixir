defmodule SetmyInfo.Boot.Lifecycle do
    @moduledoc """
    The run state of a service and its orderly stop, the same in every
    service: Spring Boot's graceful shutdown (`server.shutdown: graceful`,
    `spring.lifecycle.timeout-per-shutdown-phase`) plus a phase before it that
    an operator starts by hand.

    | Phase                 | New work | Work in progress            |
    |-----------------------|----------|-----------------------------|
    | `:running`            | accepted | runs                        |
    | `:preparing_shutdown` | refused  | runs to its end, nothing new is started |
    | `:stopping`           | refused  | drained, then the service stops |

    `prepare_shutdown/1` (REST: `POST /api/lifecycle/prepare-shutdown`) moves
    a running service to `:preparing_shutdown`, `cancel_shutdown/0` back to
    `:running`. A stop of any kind - `SIGTERM` (Kubernetes, systemd,
    `docker stop`), `bin/<app> stop`, `System.stop/1`, the REST
    `POST /api/lifecycle/shutdown` - ends the application, its supervisor
    stops this process first (it is the last child) and `terminate/2` drains
    the participants within `smi.lifecycle.shutdownTimeout`. A stop that was
    prepared in advance is faster: the participants have been draining since.
    `SIGKILL` and a power cut cannot be handled here; that is what the
    participants' recovery at the next start is for.

    ## Participants

    The parts of a service with work in progress (an engine, a queue
    consumer) implement `SetmyInfo.Boot.Lifecycle.Participant` and are named
    in the child spec:

        children = [
            Repo,
            # ... the participants' own processes ...
            Endpoint.child_spec(:my_service, Router),
            {SetmyInfo.Boot.Lifecycle, otp_app: :my_service, participants: [MyService.Engine]}
        ]

    Keep it the **last** child: children stop in reverse order, so the
    participants, the repository and the HTTP endpoint (status requests
    during the drain) are still there while it drains.

    ## Configuration

        smi:
            lifecycle:
                shutdownTimeout: 30000
                roles: [admin]

    `shutdownTimeout` (ms) bounds the drain; set Kubernetes'
    `terminationGracePeriodSeconds` above it. `roles` may use the REST
    endpoints (`SetmyInfo.Boot.Lifecycle.Plug`).
    """

    use GenServer

    require Logger

    alias SetmyInfo.Boot.Configuration

    @type phase :: :running | :preparing_shutdown | :stopping

    @default_timeout 30_000
    # Above the drain: the supervisor kills the process only after the drain had its time.
    @supervisor_margin 5_000

    @doc """
    The child spec. Options: `:otp_app` (required) and `:participants`, a
    list of `SetmyInfo.Boot.Lifecycle.Participant` modules.
    """
    @spec child_spec(keyword()) :: Supervisor.child_spec()
    def child_spec(opts) do
        app = Keyword.fetch!(opts, :otp_app)

        %{
            id: __MODULE__,
            start: {__MODULE__, :start_link, [opts]},
            shutdown: shutdown_timeout(app) + @supervisor_margin
        }
    end

    @doc "Starts the lifecycle of the service, registered as `#{inspect(__MODULE__)}`."
    @spec start_link(keyword()) :: GenServer.on_start()
    def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

    @doc "The drain limit of `app`, ms: `smi.lifecycle.shutdownTimeout`."
    @spec shutdown_timeout(atom()) :: non_neg_integer()
    def shutdown_timeout(app) do
        case Configuration.get(app, "smi.lifecycle.shutdownTimeout", @default_timeout) do
            timeout when is_integer(timeout) and timeout >= 0 -> timeout
            _not_a_timeout -> @default_timeout
        end
    end

    @doc """
    The current phase. `:running` when the lifecycle is not started (a test,
    a service without it), so a caller never refuses work because of that.
    """
    @spec phase() :: phase()
    def phase, do: :persistent_term.get({__MODULE__, :phase}, :running)

    @doc "Whether new work is accepted: the phase is `:running`."
    @spec accepting?() :: boolean()
    def accepting?, do: phase() == :running

    @doc """
    The phase, since when, why, and each participant's own status:

        %{phase: :preparing_shutdown, since: ~U[...], reason: "release 1.2",
          participants: %{"bpmn" => %{running_steps: 2, ...}}}
    """
    @spec status() :: map()
    def status, do: GenServer.call(__MODULE__, :status)

    @doc """
    Stops accepting new work; what runs goes on to its end. `reason` is shown
    in `status/0`. `{:error, :stopping}` once the service is stopping.
    """
    @spec prepare_shutdown(String.t()) :: :ok | {:error, :stopping}
    def prepare_shutdown(reason \\ ""), do: GenServer.call(__MODULE__, {:prepare_shutdown, reason})

    @doc "Accepts new work again. `{:error, :stopping}` once the service is stopping."
    @spec cancel_shutdown() :: :ok | {:error, :stopping}
    def cancel_shutdown, do: GenServer.call(__MODULE__, :cancel_shutdown)

    @doc """
    `:ok` while the service accepts work, `:error` otherwise: an actuator
    check for a readiness probe that should take a preparing service out of
    a load balancer (`checks: [lifecycle: {SetmyInfo.Boot.Lifecycle, :health, []}]`).
    """
    @spec health() :: :ok | :error
    def health, do: if(accepting?(), do: :ok, else: :error)

    @impl GenServer
    def init(opts) do
        # terminate/2 runs on the supervisor's stop only when exits are trapped.
        Process.flag(:trap_exit, true)
        app = Keyword.fetch!(opts, :otp_app)
        put_phase(:running)

        {:ok,
         %{
             app: app,
             participants: Keyword.get(opts, :participants, []),
             phase: :running,
             since: DateTime.utc_now(),
             reason: ""
         }}
    end

    @impl GenServer
    def handle_call(:status, _from, state) do
        status = %{
            phase: state.phase,
            since: state.since,
            reason: state.reason,
            participants: Map.new(state.participants, &{&1.name(), safe(&1, :status, [], %{})})
        }

        {:reply, status, state}
    end

    def handle_call({:prepare_shutdown, _reason}, _from, %{phase: :stopping} = state),
        do: {:reply, {:error, :stopping}, state}

    def handle_call({:prepare_shutdown, reason}, _from, state) do
        Logger.warning("#{state.app}: preparing for shutdown #{reason}")
        Enum.each(state.participants, &safe(&1, :prepare_shutdown, [], :ok))
        {:reply, :ok, enter(state, :preparing_shutdown, reason)}
    end

    def handle_call(:cancel_shutdown, _from, %{phase: :stopping} = state),
        do: {:reply, {:error, :stopping}, state}

    def handle_call(:cancel_shutdown, _from, state) do
        Logger.warning("#{state.app}: shutdown preparation cancelled")
        Enum.each(state.participants, &safe(&1, :cancel_shutdown, [], :ok))
        {:reply, :ok, enter(state, :running, "")}
    end

    @impl GenServer
    def terminate(_reason, state) do
        timeout = shutdown_timeout(state.app)
        Logger.warning("#{state.app}: stopping, draining for at most #{timeout} ms")
        put_phase(:stopping)
        Enum.each(state.participants, &safe(&1, :prepare_shutdown, [], :ok))
        deadline = System.monotonic_time(:millisecond) + timeout
        Enum.each(state.participants, &drain(&1, deadline))
        :ok
    end

    defp drain(participant, deadline) do
        left = max(deadline - System.monotonic_time(:millisecond), 0)

        case safe(participant, :drain, [left], :ok) do
            :ok -> Logger.info("#{participant.name()}: drained")
            other -> Logger.warning("#{participant.name()}: not drained: #{inspect(other)}")
        end
    end

    defp enter(state, phase, reason) do
        put_phase(phase)
        %{state | phase: phase, since: DateTime.utc_now(), reason: reason}
    end

    # A phase change is rare and read on every request: :persistent_term.
    defp put_phase(phase), do: :persistent_term.put({__MODULE__, :phase}, phase)

    # A failing participant must not stop the others from draining.
    defp safe(participant, fun, args, fallback) do
        apply(participant, fun, args)
    rescue
        error ->
            Logger.error("#{inspect(participant)}.#{fun}: #{Exception.message(error)}")
            fallback
    catch
        :exit, reason ->
            Logger.error("#{inspect(participant)}.#{fun}: exit #{inspect(reason)}")
            fallback
    end
end
