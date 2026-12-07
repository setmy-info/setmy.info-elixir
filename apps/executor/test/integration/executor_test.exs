defmodule SetmyInfo.ExecutorIntegrationTest do
    # Integration tier: real OS processes. The first block ports java-exec's
    # ExecutorIT case by case (same scripts, same expectations); the rest
    # covers what the Elixir row adds.
    use ExUnit.Case, async: true

    @moduletag :integration
    @moduletag :unix

    alias SetmyInfo.Executor
    alias SetmyInfo.Executor.{ExecutionError, Result}

    @scripts Path.expand("../resources/sh", __DIR__)
    @normal Path.join(@scripts, "normal.sh")
    @error Path.join(@scripts, "error.sh")
    @timeout Path.join(@scripts, "timeout.sh")
    @without_exec_bit Path.join(@scripts, "withoutexec.sh")
    @echo_args Path.join(@scripts, "echo_args.sh")
    @ignore_term Path.join(@scripts, "ignore_term.sh")

    @params ["parameter1", "parameter2"]

    describe "java-exec ExecutorIT, ported" do
        test "exec_when_executing_non_existing_program" do
            assert {:error, %ExecutionError{reason: :enoent, command: "nonExisting"}} =
                     Executor.run("nonExisting", [], timeout: 1_000)
        end

        test "exec_when_executing_program_without_exec_bit" do
            # Git keeps the mode, but a checkout tool or an archive may not.
            File.chmod!(@without_exec_bit, 0o644)

            assert {:error, %ExecutionError{reason: :eacces}} =
                     Executor.run(@without_exec_bit, [], timeout: 1_000)
        end

        test "exec_watchdog: the timeout kills the program, exit status 143 (SIGTERM)" do
            started = System.monotonic_time(:millisecond)

            assert {:error, %ExecutionError{reason: :timeout} = error} =
                     Executor.run(@timeout, @params, timeout: 1_000)

            assert error.exit_status == 143
            assert error.output == "Hello timeout world!\n"
            # The script's own `sleep 5` died with it: no waiting for the child.
            assert System.monotonic_time(:millisecond) - started < 3_000
        end

        test "exec_normal" do
            assert {:ok, %Result{exit_status: 0, output: "Hello normal world!\n"}} =
                     Executor.run(@normal, @params, timeout: 1_000)
        end

        test "exec_normal_nonblocking" do
            task = Executor.async(@timeout, @params, timeout: 60_000)

            assert {:ok, %Result{exit_status: 0, output: "Hello timeout world!\n"}} =
                     Executor.await(task)
        end

        test "exec_error_overiding_normal_return" do
            assert {:ok, %Result{exit_status: 1}} = Executor.run(@error, @params, success_exit_codes: 1)
        end

        test "exec_error_overiding_normal_return_nonblocking" do
            task = Executor.async(@error, @params, success_exit_codes: 1)

            assert {:ok, %Result{exit_status: 1}} = Executor.await(task)
        end

        test "exec_when_error" do
            assert {:error, %ExecutionError{reason: :exit_status, exit_status: 1} = error} =
                     Executor.run(@error, @params, timeout: 1_000)

            assert error.output == "Hello error world!\n"
            assert error.message =~ "exited with status 1"
        end

        test "exec_when_error_nonblocking" do
            task = Executor.async(@error, @params, timeout: 1_000)

            assert {:error, %ExecutionError{reason: :exit_status, exit_status: 1}} =
                     Executor.await(task)

            assert_raise ExecutionError, fn ->
                @error |> Executor.async(@params) |> Executor.await!()
            end
        end
    end

    describe "arguments" do
        test "are passed verbatim: no splitting, globbing or expansion" do
            arguments = ["two words", "*", "$HOME", "a;b", ""]

            assert {:ok, result} = Executor.run(@echo_args, arguments)
            assert result.output |> String.split("\n") |> Enum.take(5) == arguments
        end

        test "a bare command name is looked up on PATH" do
            assert {:ok, %Result{output: "hi\n", executable: executable}} = Executor.run("echo", ["hi"])
            assert Path.type(executable) == :absolute
        end

        test "a shell is used only when asked for" do
            assert {:ok, %Result{output: "3\n"}} =
                     Executor.run("sh", ["-c", "printf 'a\\nb\\nc\\n' | wc -l | tr -d ' '"])
        end
    end

    describe "working directory" do
        test "cd sets it, and a relative command path is resolved against it" do
            assert {:ok, result} = Executor.run("./echo_args.sh", [], cd: @scripts)
            assert result.output |> String.split("\n") |> hd() == @scripts
        end

        test "a missing cd is :invalid_cd" do
            assert {:error, %ExecutionError{reason: :invalid_cd} = error} =
                     Executor.run("echo", [], cd: "/does/not/exist")

            assert error.message =~ "/does/not/exist"
        end
    end

    describe "environment" do
        test "env adds variables" do
            assert {:ok, result} =
                     Executor.run(@echo_args, [], env: %{"SMI_EXECUTOR_TEST" => "from-env"})

            assert result.output =~ "from-env\n"
        end

        test "a nil value unsets a variable" do
            System.put_env("SMI_EXECUTOR_TEST_UNSET", "set")

            assert {:ok, %Result{output: "unset\n"}} =
                     Executor.run("sh", ["-c", "echo ${SMI_EXECUTOR_TEST_UNSET:-unset}"],
                         env: [{"SMI_EXECUTOR_TEST_UNSET", nil}]
                     )
        after
            System.delete_env("SMI_EXECUTOR_TEST_UNSET")
        end
    end

    describe "output" do
        test "stderr is not captured by default, and is with stderr_to_stdout" do
            stderr_on = %{"SMI_EXECUTOR_TEST_STDERR" => "1"}

            assert {:ok, result} = Executor.run(@echo_args, [], stderr_to_stdout: false, env: stderr_on)
            refute result.output =~ "to stderr"

            assert {:ok, result} = Executor.run(@echo_args, [], stderr_to_stdout: true, env: stderr_on)
            assert result.output =~ "to stderr"
        end

        test "into: any Collectable" do
            assert {:ok, %Result{output: chunks}} = Executor.run(@normal, [], into: [])
            assert IO.iodata_to_binary(chunks) == "Hello normal world!\n"
        end

        test "several accepted exit codes" do
            assert {:ok, %Result{exit_status: 1}} = Executor.run(@error, [], success_exit_codes: [0, 1])

            assert {:ok, %Result{exit_status: 0}} =
                     Executor.run(@normal, [], success_exit_codes: [0, 1])
        end
    end

    describe "timeout" do
        test "a program that ignores SIGTERM gets SIGKILL after kill_timeout (exit status 137)" do
            assert {:error,
                    %ExecutionError{reason: :timeout, exit_status: 137, output: "Ignoring TERM\n"}} =
                     Executor.run(@ignore_term, [], timeout: 500, kill_timeout: 300)
        end

        test "leaves nothing in the caller's mailbox, not even a late SIGKILL timer" do
            # timeout.sh dies on SIGTERM, so the SIGKILL timer is still pending
            # when run/3 returns. Waiting past kill_timeout shows it was cancelled.
            assert {:error, %ExecutionError{reason: :timeout}} =
                     Executor.run(@timeout, [], timeout: 300, kill_timeout: 200)

            Process.sleep(400)
            assert {:messages, []} = Process.info(self(), :messages)
        end

        test "run! raises with the reason in the message" do
            assert_raise ExecutionError, ~r/timed out after 300 ms/, fn ->
                Executor.run!(@timeout, [], timeout: 300)
            end
        end
    end
end
