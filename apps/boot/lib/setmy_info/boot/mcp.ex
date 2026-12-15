defmodule SetmyInfo.Boot.Mcp do
    @moduledoc """
    A Model Context Protocol (MCP) server for AI agents: JSON-RPC 2.0 over the
    Streamable HTTP transport, answering with JSON (no SSE stream, no session).
    A service implements `SetmyInfo.Boot.Mcp.Server` and mounts
    `SetmyInfo.Boot.Mcp.Plug`:

        forward "/mcp", to: SetmyInfo.Boot.Mcp.Plug, init_opts: [server: MyService.Mcp]

    `handle/3` is the protocol without HTTP, for the plug and for tests:

    | Method                     | Answer                                                         |
    |----------------------------|----------------------------------------------------------------|
    | `initialize`               | protocol version, capabilities of what the server has, server info |
    | `ping`                     | `{}`                                                           |
    | `tools/list`               | the tools the caller's roles allow, without their `roles`       |
    | `tools/call`               | arguments checked against `inputSchema`, then `call_tool/3`    |
    | `resources/list`, `resources/templates/list`, `resources/read` | the server's resources       |
    | `prompts/list`, `prompts/get` | the server's prompts                                        |
    | a notification (no `id`)   | nothing: `:accepted` (HTTP 202)                                |
    | a list (JSON-RPC batch)    | the answers of its requests                                    |

    Errors: a failing tool is a result with `isError: true` and a message the
    agent can act on (invalid arguments included, so it can correct itself);
    an unknown method, tool, prompt or resource is a JSON-RPC error
    (-32601, -32602, -32002); an exception is -32603 without its text.
    """

    require Logger

    alias SetmyInfo.Boot.Mcp.Schema

    @protocol_versions ["2025-06-18", "2025-03-26", "2024-11-05"]

    @type context :: %{principal: SetmyInfo.Boot.Security.Principal.t() | nil}
    @type answer :: {:reply, map()} | :accepted | [map()]

    @doc "The protocol versions answered, newest first."
    @spec protocol_versions() :: [String.t()]
    def protocol_versions, do: @protocol_versions

    @doc """
    Answers one decoded JSON-RPC message, or a list of them, for `server`
    (a `SetmyInfo.Boot.Mcp.Server`) and the caller's `context`.
    """
    @spec handle(term(), module(), context()) :: answer()
    def handle(messages, server, context) when is_list(messages) do
        case messages
             |> Enum.map(&handle(&1, server, context))
             |> Enum.flat_map(fn
                 {:reply, reply} -> [reply]
                 _accepted -> []
             end) do
            [] -> :accepted
            replies -> replies
        end
    end

    def handle(%{"jsonrpc" => "2.0", "method" => method} = message, server, context)
        when is_binary(method) do
        if Map.has_key?(message, "id") do
            {:reply, request(message["id"], method, params(message), server, context)}
        else
            :accepted
        end
    end

    # A client's answer to a server request (none are sent): nothing to do.
    def handle(%{"jsonrpc" => "2.0", "id" => _id} = message, _server, _context)
        when is_map_key(message, "result") or is_map_key(message, "error"),
        do: :accepted

    def handle(_invalid, _server, _context), do: {:reply, error(nil, -32_600, "Invalid Request")}

    defp params(%{"params" => params}) when is_map(params), do: params
    defp params(_message), do: %{}

    defp request(id, method, params, server, context) do
        dispatch(id, method, params, server, context)
    rescue
        exception ->
            Logger.error(
                "MCP #{method} failed: " <> Exception.format(:error, exception, __STACKTRACE__)
            )

            error(id, -32_603, "Internal error")
    end

    defp dispatch(id, "initialize", params, server, _context) do
        requested = params["protocolVersion"]
        version = if requested in @protocol_versions, do: requested, else: hd(@protocol_versions)

        result =
            %{
                protocolVersion: version,
                capabilities: capabilities(server),
                serverInfo: server.server_info()
            }
            |> put_present(:instructions, server.instructions())

        ok(id, result)
    end

    defp dispatch(id, "ping", _params, _server, _context), do: ok(id, %{})

    defp dispatch(id, "tools/list", _params, server, context) do
        tools = server |> allowed_tools(context) |> Enum.map(&Map.delete(&1, :roles))
        ok(id, %{tools: tools})
    end

    defp dispatch(id, "tools/call", %{"name" => name} = params, server, context) do
        case Enum.find(allowed_tools(server, context), &(&1.name == name)) do
            nil -> error(id, -32_602, "Unknown tool: #{name}")
            tool -> ok(id, call_tool(tool, Map.get(params, "arguments") || %{}, server, context))
        end
    end

    defp dispatch(id, "resources/list", _params, server, _context),
        do: ok(id, %{resources: server.resources()})

    defp dispatch(id, "resources/templates/list", _params, server, _context),
        do: ok(id, %{resourceTemplates: server.resource_templates()})

    defp dispatch(id, "resources/read", %{"uri" => uri}, server, context) when is_binary(uri) do
        case server.read_resource(uri, context) do
            {:ok, contents} -> ok(id, %{contents: contents})
            {:error, :not_found} -> error(id, -32_002, "Resource not found", %{uri: uri})
        end
    end

    defp dispatch(id, "prompts/list", _params, server, _context),
        do: ok(id, %{prompts: server.prompts()})

    defp dispatch(id, "prompts/get", %{"name" => name} = params, server, context)
         when is_binary(name) do
        arguments = Map.get(params, "arguments") || %{}

        with %{} = prompt <- Enum.find(server.prompts(), &(&1.name == name)),
             :ok <- required_arguments(prompt, arguments),
             {:ok, result} <- server.get_prompt(name, arguments, context) do
            ok(id, result)
        else
            nil -> error(id, -32_602, "Unknown prompt: #{name}")
            {:error, :not_found} -> error(id, -32_602, "Unknown prompt: #{name}")
            {:error, message} -> error(id, -32_602, message)
        end
    end

    defp dispatch(id, method, _params, _server, _context)
         when method in ["tools/call", "resources/read", "prompts/get"],
         do: error(id, -32_602, "Invalid params")

    defp dispatch(id, method, _params, _server, _context),
        do: error(id, -32_601, "Method not found: #{method}")

    defp capabilities(server) do
        [
            tools: server.tools() != [] && %{listChanged: false},
            resources:
                (server.resources() != [] or server.resource_templates() != []) &&
                    %{subscribe: false, listChanged: false},
            prompts: server.prompts() != [] && %{listChanged: false}
        ]
        |> Enum.filter(fn {_name, value} -> value end)
        |> Map.new()
    end

    # A tool without :roles, or with [], is for every authenticated caller.
    defp allowed_tools(server, context) do
        principal = context[:principal]

        Enum.filter(server.tools(), fn tool ->
            roles = Map.get(tool, :roles, [])
            roles == [] or (principal != nil and Enum.any?(roles, &(&1 in principal.roles)))
        end)
    end

    defp call_tool(tool, arguments, server, context) do
        with :ok <- Schema.validate(Map.get(tool, :inputSchema, %{type: "object"}), arguments),
             {:ok, result} <- server.call_tool(tool.name, arguments, context) do
            tool_result(result)
        else
            {:error, message} -> %{content: [text(message)], isError: true}
        end
    end

    defp tool_result(text) when is_binary(text), do: %{content: [text(text)], isError: false}

    # Structured content: also as JSON text, for clients that read only `content`.
    defp tool_result(%{structured: structured} = result) do
        text = Map.get(result, :text) || JSON.encode!(structured)
        %{content: [text(text)], structuredContent: structured, isError: false}
    end

    defp tool_result(%{content: content}) when is_list(content),
        do: %{content: content, isError: false}

    defp text(text), do: %{type: "text", text: text}

    defp required_arguments(prompt, arguments) do
        missing =
            for %{name: name, required: true} <- Map.get(prompt, :arguments, []),
                arguments[name] in [nil, ""],
                do: name

        if missing == [],
            do: :ok,
            else: {:error, "Missing required arguments: " <> Enum.join(missing, ", ")}
    end

    defp put_present(map, _key, nil), do: map
    defp put_present(map, key, value), do: Map.put(map, key, value)

    defp ok(id, result), do: %{jsonrpc: "2.0", id: id, result: result}

    @doc false
    @spec error(term(), integer(), String.t(), map() | nil) :: map()
    def error(id, code, message, data \\ nil) do
        error =
            if data,
                do: %{code: code, message: message, data: data},
                else: %{code: code, message: message}

        %{jsonrpc: "2.0", id: id, error: error}
    end
end
