defmodule SetmyInfo.ExecutorTest do
    # Unit tier: nothing here starts an OS process or touches the filesystem -
    # only the checks that reject a call before anything is spawned.
    use ExUnit.Case, async: true

    alias SetmyInfo.Executor
    alias SetmyInfo.Executor.ExecutionError

    describe "no command (java-exec: parameters not passed / zero items)" do
        for command <- [nil, "", "   "] do
            test "#{inspect(command)} is an :no_command error, not an exception" do
                assert {:error, %ExecutionError{reason: :no_command} = error} =
                         Executor.run(unquote(command))

                assert error.message == "No command given for execution"
            end
        end

        test "run! raises it" do
            assert_raise ExecutionError, "No command given for execution", fn -> Executor.run!(nil) end
        end

        test "async + await returns it, await! raises it" do
            assert {:error, %ExecutionError{reason: :no_command}} =
                     nil |> Executor.async() |> Executor.await()

            assert_raise ExecutionError, fn -> nil |> Executor.async() |> Executor.await!() end
        end
    end

    describe "invalid options are programming errors and raise ArgumentError" do
        test "unknown option" do
            assert_raise ArgumentError, ~r/unknown keys \[:timout\]/, fn ->
                Executor.run("true", [], timout: 1)
            end
        end

        test "args that are not a list of strings" do
            assert_raise ArgumentError, ~r/args must be a list of strings/, fn ->
                Executor.run("echo", [1])
            end

            assert_raise ArgumentError, ~r/args must be a list of strings/, fn ->
                # Wrong on purpose. Picked out of a list at runtime, so the type
                # checker cannot flag the call at compile time.
                Executor.run("echo", Enum.at([["a", "b"], "a b"], 1))
            end
        end

        test "timeout" do
            assert_raise ArgumentError, ~r/timeout must be/, fn ->
                Executor.run("true", [], timeout: 0)
            end

            assert_raise ArgumentError, ~r/timeout must be/, fn ->
                Executor.run("true", [], timeout: "60")
            end
        end

        test "success_exit_codes" do
            assert_raise ArgumentError, ~r/success_exit_codes/, fn ->
                Executor.run("true", [], success_exit_codes: [])
            end

            assert_raise ArgumentError, ~r/success_exit_codes/, fn ->
                Executor.run("true", [], success_exit_codes: [-1])
            end
        end

        test "env, cd, stderr_to_stdout, kill_timeout" do
            assert_raise ArgumentError, ~r/env entries/, fn ->
                Executor.run("true", [], env: [{"A", 1}])
            end

            assert_raise ArgumentError, ~r/cd must be/, fn -> Executor.run("true", [], cd: ~c"/tmp") end

            assert_raise ArgumentError, ~r/stderr_to_stdout/, fn ->
                Executor.run("true", [], stderr_to_stdout: 1)
            end

            assert_raise ArgumentError, ~r/kill_timeout/, fn ->
                Executor.run("true", [], kill_timeout: -1)
            end
        end

        test "async validates in the caller, before the task starts" do
            assert_raise ArgumentError, fn -> Executor.async("true", [], timeout: 0) end
        end
    end

    describe "ExecutionError messages" do
        test "name the command and the reason" do
            assert ExecutionError.new(:enoent, command: "x").message ==
                     ~s(Couldn't execute command "x": not found)

            assert ExecutionError.new(:eacces, command: "x").message ==
                     ~s(Couldn't execute command "x": not executable \(permission denied\))

            assert ExecutionError.new(:invalid_cd, command: "x", detail: "/nope").message ==
                     ~s(Couldn't execute command "x": working directory "/nope" does not exist)

            assert ExecutionError.new(:timeout, command: "x", exit_status: 143, detail: 1000).message ==
                     ~s(Command "x" timed out after 1000 ms and was killed \(exit status 143\))

            assert ExecutionError.new(:exit_status, command: "x", exit_status: 1, detail: [0]).message ==
                     ~s(Command "x" exited with status 1 \(accepted: [0]\))
        end
    end
end
