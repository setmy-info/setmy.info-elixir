defmodule SetmyInfo.Boot.Mcp.Server do
    @moduledoc """
    What an MCP server of a service offers: tools, resources and prompts.
    `use SetmyInfo.Boot.Mcp.Server` gives empty defaults, so a server defines
    only what it has (`SetmyInfo.ExampleService.Mcp` shows every case).

    **Tools** are actions the agent decides to call. Each is a map:

        %{
            name: "get_example",                  # lowercase, underscores
            title: "Get an example",              # for people
            description: "...",                   # for the model: what, when, what it returns
            inputSchema: %{type: "object", properties: %{...}, required: [...]},
            outputSchema: %{...},                 # optional: then return %{structured: map}
            annotations: %{readOnlyHint: true},   # optional hints for the client
            roles: ["user", "admin"]              # optional: who sees and calls it; [] = every caller
        }

    `call_tool/3` gets arguments already checked against `inputSchema`
    (`SetmyInfo.Boot.Mcp.Schema`) and answers `{:ok, text}`,
    `{:ok, %{structured: map}}` (optionally with `text:`), `{:ok, %{content: [...]}}`
    or `{:error, message}` - a message the agent can act on.

    **Resources** are data the client may read and show or attach: a list
    (`resources/0`, fixed URIs) and URI templates (`resource_templates/0`,
    `example://examples/{id}`); `read_resource/2` answers both.

    **Prompts** are templates the user picks (slash commands in Claude Code);
    `get_prompt/3` gets the string arguments, the required ones checked.

    The context has the caller's `:principal` (`SetmyInfo.Boot.Security.Principal`):
    take the tenant and the user from it, never from arguments.
    """

    alias SetmyInfo.Boot.Mcp

    @callback server_info() :: %{
                required(:name) => String.t(),
                required(:version) => String.t(),
                optional(atom()) => term()
              }
    @callback instructions() :: String.t() | nil
    @callback tools() :: [map()]
    @callback call_tool(String.t(), map(), Mcp.context()) ::
                {:ok, String.t() | map()} | {:error, String.t()}
    @callback resources() :: [map()]
    @callback resource_templates() :: [map()]
    @callback read_resource(String.t(), Mcp.context()) :: {:ok, [map()]} | {:error, :not_found}
    @callback prompts() :: [map()]
    @callback get_prompt(String.t(), map(), Mcp.context()) ::
                {:ok, map()} | {:error, :not_found | String.t()}

    defmacro __using__(_opts) do
        quote do
            @behaviour SetmyInfo.Boot.Mcp.Server

            @impl SetmyInfo.Boot.Mcp.Server
            def instructions, do: nil

            @impl SetmyInfo.Boot.Mcp.Server
            def tools, do: []

            @impl SetmyInfo.Boot.Mcp.Server
            def call_tool(_name, _arguments, _context), do: {:error, "unknown tool"}

            @impl SetmyInfo.Boot.Mcp.Server
            def resources, do: []

            @impl SetmyInfo.Boot.Mcp.Server
            def resource_templates, do: []

            @impl SetmyInfo.Boot.Mcp.Server
            def read_resource(_uri, _context), do: {:error, :not_found}

            @impl SetmyInfo.Boot.Mcp.Server
            def prompts, do: []

            @impl SetmyInfo.Boot.Mcp.Server
            def get_prompt(_name, _arguments, _context), do: {:error, :not_found}

            defoverridable instructions: 0,
                           tools: 0,
                           call_tool: 3,
                           resources: 0,
                           resource_templates: 0,
                           read_resource: 2,
                           prompts: 0,
                           get_prompt: 3
        end
    end
end
