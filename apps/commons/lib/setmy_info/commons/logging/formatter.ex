defmodule SetmyInfo.Commons.Logging.Formatter do
    @moduledoc """
    Log lines in Spring Boot's default console layout, so the logs of Elixir
    and Java services read and parse the same way:

        2026-12-10T08:00:00.123Z  INFO 41211 --- [example_service] [      <0.250.0>] S.E.Router                               : GET /api/examples request_id=GJ3m

    | Spring Boot (logback default) | Here                                                    |
    |-------------------------------|---------------------------------------------------------|
    | ISO 8601 time with offset     | ISO 8601 time, `Z` with `utc_log: true`                 |
    | level, 5 wide                 | `ERROR`, ` WARN`, ` INFO`, `DEBUG`                      |
    | process id                    | OS process id of the BEAM                               |
    | `--- [spring.application.name]` | `--- [application]`, the OTP application of the code  |
    | `[thread]`, 15 wide           | `[Erlang process]`, 15 wide                             |
    | logger name, 40 wide, abbreviated to 39 | module, 40 wide, abbreviated the same way     |
    | `: message`                   | `: message`, then the other metadata as `key=value`     |

        config :logger, utc_log: true

        config :logger, :default_formatter,
            format: {SetmyInfo.Commons.Logging.Formatter, :format},
            metadata: [:application, :mfa, :pid, :request_id]

    Only the metadata listed in `:metadata` reaches the formatter: list
    `:application`, `:mfa` and `:pid` for the layout, and whatever else should
    follow the message (`:request_id`).
    """

    @layout_keys [:application, :mfa, :module, :pid]
    @logger_width 40

    @doc "Formats one log event, the `{module, function}` form of `Logger.Formatter`."
    @spec format(Logger.level(), IO.chardata(), Logger.Formatter.date_time_ms(), keyword()) ::
            IO.chardata()
    def format(level, message, timestamp, metadata) do
        [
            timestamp(timestamp),
            " ",
            level(level),
            " ",
            System.pid(),
            " --- [",
            application(metadata),
            "] [",
            String.pad_leading(process(metadata), 15),
            "] ",
            String.pad_trailing(logger_name(metadata), @logger_width),
            " : ",
            message,
            extra(metadata),
            "\n"
        ]
    end

    @doc """
    `name` shortened as logback's `%logger{39}` does: leading segments become
    their first letter, left to right, until it fits.

        iex> SetmyInfo.Commons.Logging.Formatter.abbreviate("SetmyInfo.ExampleService.GraphQL.Resolvers", 30)
        "S.E.GraphQL.Resolvers"
    """
    @spec abbreviate(String.t(), pos_integer()) :: String.t()
    def abbreviate(name, width) do
        segments = String.split(name, ".")
        abbreviate(segments, length(segments) - 1, 0, width)
    end

    defp abbreviate(segments, last, index, width) do
        joined = Enum.join(segments, ".")

        if String.length(joined) <= width or index >= last do
            joined
        else
            segments
            |> List.update_at(index, &String.first/1)
            |> abbreviate(last, index + 1, width)
        end
    end

    defp timestamp({{year, month, day}, {hour, minute, second, millisecond}}) do
        zone = if Application.get_env(:logger, :utc_log, false), do: "Z", else: ""

        :io_lib.format("~4..0B-~2..0B-~2..0BT~2..0B:~2..0B:~2..0B.~3..0B~ts", [
            year,
            month,
            day,
            hour,
            minute,
            second,
            millisecond,
            zone
        ])
    end

    defp level(level) when level in [:emergency, :alert, :critical, :error], do: "ERROR"
    defp level(:warning), do: " WARN"
    defp level(level) when level in [:notice, :info], do: " INFO"
    defp level(:debug), do: "DEBUG"

    defp application(metadata), do: to_string(Keyword.get(metadata, :application, "-"))

    defp process(metadata) do
        case Keyword.get(metadata, :pid) do
            pid when is_pid(pid) -> pid |> :erlang.pid_to_list() |> to_string()
            _none -> "-"
        end
    end

    defp logger_name(metadata) do
        module =
            case Keyword.get(metadata, :mfa) do
                {module, _function, _arity} -> module
                _none -> Keyword.get(metadata, :module)
            end

        case module do
            nil -> "-"
            module -> module |> module_name() |> abbreviate(@logger_width - 1)
        end
    end

    defp module_name(module) do
        case Atom.to_string(module) do
            "Elixir." <> name -> name
            erlang_module -> erlang_module
        end
    end

    defp extra(metadata) do
        for {key, value} <- metadata,
            key not in @layout_keys,
            do: [" ", Atom.to_string(key), "=", value(value)]
    end

    defp value(value) when is_binary(value), do: value
    defp value(value) when is_atom(value) or is_number(value), do: to_string(value)
    defp value(value), do: inspect(value)
end
