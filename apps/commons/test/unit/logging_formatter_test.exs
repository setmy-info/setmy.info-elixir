defmodule SetmyInfo.Commons.Logging.FormatterTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Commons.Logging.Formatter

    doctest SetmyInfo.Commons.Logging.Formatter

    @timestamp {{2026, 12, 10}, {8, 5, 3, 7}}

    defp line(level, metadata),
        do: level |> Formatter.format("Hello", @timestamp, metadata) |> IO.chardata_to_string()

    test "the Spring Boot layout: time, level, pid, application, process, logger, message" do
        metadata = [
            application: :example_service,
            mfa: {SetmyInfo.ExampleService.Router, :call, 2},
            pid: self()
        ]

        pid = self() |> :erlang.pid_to_list() |> to_string()
        os_pid = System.pid()

        assert line(:info, metadata) =~
                 ~r/^2026-12-10T08:05:03\.007Z?  INFO #{os_pid} --- \[example_service\] \[ *\Q#{pid}\E\] /

        assert line(:info, metadata) =~ ~r/\] SetmyInfo\.ExampleService\.Router {10}: Hello\n$/
    end

    test "levels are 5 wide, as Spring Boot's" do
        assert line(:error, []) =~ ~r/ ERROR /
        assert line(:critical, []) =~ ~r/ ERROR /
        assert line(:warning, []) =~ ~r/  WARN /
        assert line(:notice, []) =~ ~r/  INFO /
        assert line(:debug, []) =~ ~r/ DEBUG /
    end

    test "without metadata the fields are dashes, and the module comes from :module too" do
        assert line(:info, []) =~ ~r/ --- \[-\] \[ {14}-\] - {40}: Hello\n$/
        assert line(:info, module: :logger) =~ ~r/\] logger {35}: Hello\n$/
    end

    test "other metadata follows the message" do
        assert line(:info, request_id: "F1", user: :alice, count: 3, ref: {1, 2}) =~
                 ~r/: Hello request_id=F1 user=alice count=3 ref=\{1, 2\}\n$/
    end

    test "a long module name is abbreviated to 39 characters, the last segment never" do
        assert line(:info, module: SetmyInfo.ExampleService.GraphQL.Resolvers.Very.Long.Name) =~
                 ~r/\] S\.E\.GraphQL\.Resolvers\.Very\.Long\.Name {5}: /

        assert Formatter.abbreviate("Short", 3) == "Short"
        assert Formatter.abbreviate("A.B.Cdefghij", 3) == "A.B.Cdefghij"
    end
end
