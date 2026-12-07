defmodule SetmyInfo.Executor.Runner do
    @moduledoc false
    # The port side of SetmyInfo.Executor: resolve the executable, open the
    # port, collect output until the exit status arrives or the timeout fires.
    # Options arrive already validated (SetmyInfo.Executor.validate!/2).

    alias SetmyInfo.Executor.{ExecutionError, Result}

    @spec run(String.t() | nil, [String.t()], keyword()) ::
            {:ok, Result.t()} | {:error, ExecutionError.t()}
    def run(command, args, options) do
        cd = Keyword.fetch!(options, :cd)

        with :ok <- check_command(command, args),
             :ok <- check_cd(command, args, cd),
             {:ok, executable} <- resolve(command, args, cd),
             {:ok, port} <- open(command, executable, args, options) do
            started = System.monotonic_time(:millisecond)
            outcome = collect(port, options)
            duration_ms = System.monotonic_time(:millisecond) - started
            to_result(outcome, command, executable, args, duration_ms, options)
        end
    end

    defp check_command(command, args) do
        if is_binary(command) and String.trim(command) != "",
            do: :ok,
            else: {:error, ExecutionError.new(:no_command, command: command, args: args)}
    end

    defp check_cd(_command, _args, nil), do: :ok

    defp check_cd(command, args, cd) do
        if File.dir?(cd),
            do: :ok,
            else: {:error, ExecutionError.new(:invalid_cd, command: command, args: args, detail: cd)}
    end

    # A command with a path separator is a path - relative ones against :cd,
    # as after a `cd` in a shell. A bare name is looked up on PATH.
    defp resolve(command, args, cd) do
        if String.contains?(command, ["/", "\\"]) do
            path = Path.expand(command, cd || File.cwd!())

            if File.regular?(path),
                do: {:ok, path},
                else: {:error, ExecutionError.new(:enoent, command: command, args: args)}
        else
            case System.find_executable(command) do
                nil -> {:error, ExecutionError.new(:enoent, command: command, args: args)}
                path -> {:ok, path}
            end
        end
    end

    defp open(command, executable, args, options) do
        port_options =
            [:binary, :exit_status, :use_stdio, :hide, args: args, env: port_env(options[:env])]
            |> add_if(options[:cd], &{:cd, &1})
            |> add_if(options[:stderr_to_stdout], fn _ -> :stderr_to_stdout end)

        {:ok, Port.open({:spawn_executable, executable}, port_options)}
    rescue
        error in ErlangError ->
            reason = if error.original == :eacces, do: :eacces, else: :enoent
            {:error, ExecutionError.new(reason, command: command, args: args)}
    end

    defp add_if(port_options, nil, _build), do: port_options
    defp add_if(port_options, false, _build), do: port_options
    defp add_if(port_options, value, build), do: port_options ++ [build.(value)]

    defp port_env(env) do
        Enum.map(env, fn
            {name, nil} -> {String.to_charlist(name), false}
            {name, value} -> {String.to_charlist(name), String.to_charlist(value)}
        end)
    end

    # Loop state: the collectable's accumulator, whether the timeout fired,
    # and the pending SIGKILL timer (nil until a timeout).
    defp collect(port, options) do
        {initial, collector} = Collectable.into(options[:into])
        timer_ref = make_ref()
        timer = start_timer(options[:timeout], timer_ref)
        state = %{acc: initial, timed_out?: false, force_timer: nil}

        {status, state} = loop(port, collector, timer_ref, state, options)

        cancel_timers([timer, state.force_timer], timer_ref)
        {status, state.timed_out?, collector.(state.acc, :done)}
    end

    defp loop(port, collector, timer_ref, state, options) do
        receive do
            {^port, {:data, data}} ->
                loop(
                    port,
                    collector,
                    timer_ref,
                    %{state | acc: collector.(state.acc, {:cont, data})},
                    options
                )

            {^port, {:exit_status, status}} ->
                {status, state}

            {:executor_timeout, ^timer_ref} ->
                force_timer = terminate(port, options[:kill_timeout], timer_ref)

                loop(
                    port,
                    collector,
                    timer_ref,
                    %{state | timed_out?: true, force_timer: force_timer},
                    options
                )

            {:executor_force_kill, ^timer_ref, os_pid} ->
                signal(os_pid, "KILL")
                loop(port, collector, timer_ref, %{state | force_timer: nil}, options)
        end
    end

    defp start_timer(:infinity, _timer_ref), do: nil

    defp start_timer(timeout, timer_ref),
        do: Process.send_after(self(), {:executor_timeout, timer_ref}, timeout)

    # Cancels both timers and drops their messages if already delivered, so
    # nothing of this run is left in the caller's mailbox - and, above all, no
    # SIGKILL goes out later to a process group id the OS may have reused.
    defp cancel_timers(timers, timer_ref) do
        timers |> Enum.reject(&is_nil/1) |> Enum.each(&Process.cancel_timer/1)

        receive do
            {:executor_timeout, ^timer_ref} -> :ok
        after
            0 -> :ok
        end

        receive do
            {:executor_force_kill, ^timer_ref, _os_pid} -> :ok
        after
            0 -> :ok
        end
    end

    # SIGTERM to the process group (the port program is a session leader, so
    # its pid is the group id), and a timer for SIGKILL if it is still there
    # after the grace period. The exit status still arrives through the port.
    defp terminate(port, kill_timeout, timer_ref) do
        case Port.info(port, :os_pid) do
            {:os_pid, os_pid} ->
                signal(os_pid, "TERM")
                Process.send_after(self(), {:executor_force_kill, timer_ref, os_pid}, kill_timeout)

            nil ->
                nil
        end
    end

    defp signal(os_pid, signal) do
        case :os.type() do
            {:win32, _} ->
                System.cmd("taskkill", ["/PID", to_string(os_pid), "/T", "/F"], stderr_to_stdout: true)

            _unix ->
                System.cmd("kill", ["-#{signal}", "-#{os_pid}"], stderr_to_stdout: true)
        end
    end

    defp to_result({status, true, output}, command, _executable, args, _duration_ms, options) do
        {:error,
         ExecutionError.new(:timeout,
             command: command,
             args: args,
             exit_status: status,
             output: output,
             detail: options[:timeout]
         )}
    end

    defp to_result({status, false, output}, command, executable, args, duration_ms, options) do
        accepted = options[:success_exit_codes]

        if status in accepted do
            {:ok,
             %Result{
                 command: command,
                 executable: executable,
                 args: args,
                 exit_status: status,
                 output: output,
                 duration_ms: duration_ms
             }}
        else
            {:error,
             ExecutionError.new(:exit_status,
                 command: command,
                 args: args,
                 exit_status: status,
                 output: output,
                 detail: accepted
             )}
        end
    end
end
