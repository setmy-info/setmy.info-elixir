# MCP: a service as tools for AI agents

The Model Context Protocol (MCP) lets an AI agent use a service. Agents include Claude Code, Cursor, VS Code Copilot,
Codex and your own agents. The service describes what it offers; the agent reads the descriptions and decides itself
when to call what.

- **Tools** are actions the model calls: "list the examples", "create one".
- **Resources** are data the client reads and attaches: a document or a row by URI.
- **Prompts** are templates the user picks; in Claude Code they are slash commands.

Every service of this template can offer MCP next to REST and GraphQL:

- **`boot` has the protocol:** `SetmyInfo.Boot.Mcp` (JSON-RPC), `SetmyInfo.Boot.Mcp.Plug` (HTTP),
  `SetmyInfo.Boot.Mcp.Server` (what a service implements) and `SetmyInfo.Boot.Mcp.Schema` (argument checks).
- **`example_service` has every case once**, in `SetmyInfo.ExampleService.Mcp` at `POST /mcp`.
- **The same JWT as the REST API**, the same roles and the same tenant.

## How it works

The transport is MCP Streamable HTTP. It is one endpoint, `POST /mcp`, and each request is a JSON-RPC 2.0 message:

```
agent                                   service
  | POST /mcp initialize              ->  | protocol version, capabilities, server info, instructions
  | POST /mcp notifications/initialized -> | 202
  | POST /mcp tools/list              ->  | the tools this token's roles may call
  |   ... the model decides to use a tool ...
  | POST /mcp tools/call {name, arguments} -> | content (text), structuredContent, isError
```

| Request                        | Answer                                                                       |
|--------------------------------|------------------------------------------------------------------------------|
| a request (has `id`)           | 200, JSON-RPC answer                                                         |
| a notification (no `id`)       | 202, no body                                                                 |
| without a valid token          | 401, `WWW-Authenticate: Bearer`                                              |
| `Origin` header not allowed    | 403: a web page must not reach the server (DNS rebinding)                    |
| unknown `MCP-Protocol-Version` | 400                                                                          |
| GET, DELETE                    | 405: no server-sent event stream and no sessions; every request stands alone |

Protocol versions answered: 2025-06-18, 2025-03-26 and 2024-11-05.

Being stateless, it scales like the REST API: any instance answers any request.

## The example: every case once

`apps/example_service/lib/setmy_info/example_service/mcp.ex`:

| Name                      | Kind              | Case it shows                                                                                       |
|---------------------------|-------------------|-----------------------------------------------------------------------------------------------------|
| `hello`                   | tool              | read-only, an optional argument, plain text, no tenant needed                                       |
| `list_examples`           | tool              | tenant data, `outputSchema` with `structuredContent`, a limit                                       |
| `get_example`             | tool              | a required integer argument; "not found" is a tool error that tells the model what to do next       |
| `create_example`          | tool              | a write, `roles: ["admin"]`: other callers neither see nor call it; the service's validation errors |
| `example://service/info`  | resource          | a fixed URI, JSON                                                                                   |
| `example://examples/{id}` | resource template | one row of the caller's tenant by URI                                                               |
| `review_examples`         | prompt            | an argument, the tenant's data embedded as a resource                                               |

**Errors**, three kinds:

- **A problem the model can fix** is a tool result with `isError: true` and a sentence telling it what to do.
  Examples: invalid arguments (checked against `inputSchema` before your code runs), "no example 7, call
  list_examples", a validation error.
- **A wrong call** is a JSON-RPC error: an unknown method (-32601), an unknown or forbidden tool (-32602), a missing
  resource (-32002).
- **A bug** is -32603 `Internal error`. The exception goes to the log only, never to the agent.

## Adding MCP to a service

1. **A server module.** Write `use SetmyInfo.Boot.Mcp.Server` and define `server_info/0`, plus what you offer:
   `tools/0` and `call_tool/3`, `resources/0`, `resource_templates/0` and `read_resource/2`, `prompts/0` and
   `get_prompt/3`. Everything left out is empty. Start from a copy of `SetmyInfo.ExampleService.Mcp`.
2. **Mount it in the router**, after `Authentication` and `Plug.Parsers` like the REST routes:
   ```elixir
   forward("/mcp", to: SetmyInfo.Boot.Mcp.Plug, init_opts: [server: MyService.Mcp])
   ```
   The options are:
    - `roles: ["agent"]` to let only some tokens use MCP at all;
    - `allowed_origins: ["https://..."]` only if a browser page must call it.
3. **Tests** in the three tiers, as `example_service` has them:
    - unit: `Plug.Test` on the router, with no database (`router_test.exs`, "MCP before the database");
    - integration: the tools on the database (`service_test.exs`, "MCP");
    - e2e: initialize and a tool against the release (`server_test.exs`).

   `Client.mcp/4` in `test/support/client.exs` sends one request.

## Designing tools for a model

The model only knows a tool from its name, description and schema. Write those for the model.

- **Name:** a verb and a noun in snake case: `list_examples`, `create_invoice`. Keep tools few and distinct; ten
  similar tools confuse more than they help.
- **Description:** what the tool does, when to use it, and what it returns. Name the other tool to use first, e.g.
  "Use list_examples to find ids". Use the server's `instructions` for what concerns all tools.
- **`inputSchema`:** small and strict. Use `additionalProperties: false`, `required`, `maxLength`,
  `minimum`/`maximum` and `enum`. Describe every property. Prefer ids and enums to free text.
- **Results:** short and useful. Put a limit on lists, return the ids the next call needs, and add `outputSchema`
  with `structuredContent` when a program reads the result. The same result also goes into the text, for clients
  that read only text.
- **Error messages:** say what to do next, not only what failed.
- **`annotations`:** set `readOnlyHint` and `destructiveHint`/`idempotentHint` honestly. Clients use them to decide
  what to confirm with the user, but they are hints: the server still checks roles.
- **Tenant and user come from the token**, in the context's `principal`, never from an argument. A model can be
  talked into passing another tenant's id.
- **Use roles** to give agents only what they need. A token made for an agent can carry a role like `agent`, or
  only `user`.
- **Watch what you return.** Tool output goes into the model's context: no secrets, no more personal data than the
  task needs. Text that users wrote can contain instructions aimed at the model ("prompt injection"). Return it as
  data, and keep destructive tools behind roles and confirmations.
- **REST and MCP side by side.** Tools call the same service layer as the REST routes (`Examples.*`), so the rules
  are in one place.

## Connecting agents

All of them need the URL and a bearer token; make the token as for the REST API (README, "With a token"). Keep
tokens in the environment and out of files you commit.

### Claude Code

```sh
export EXAMPLE_TOKEN=...    # a token with roles and a tenant

# for you, in every project:
claude mcp add --transport http --scope user example http://127.0.0.1:8141/mcp \
    --header "Authorization: Bearer ${EXAMPLE_TOKEN}"

claude mcp list             # the server and whether it connects
claude mcp get example
claude mcp remove example
```

Note that `claude mcp add` stores the token as typed. For a team, commit `.mcp.json` in the project root instead.
Claude Code expands `${VAR}` there from each user's environment, so the token is not in the file:

```json
{
    "mcpServers": {
        "example": {
            "type": "http",
            "url": "http://127.0.0.1:8141/mcp",
            "headers": { "Authorization": "Bearer ${EXAMPLE_TOKEN}" }
        }
    }
}
```

Claude Code asks once before using a project's `.mcp.json` servers. Then, in a session:

- `/mcp` shows the servers, their state and tools.
- Ask in plain words: "list my examples", "create an example saying Tere". Claude picks `list_examples` or
  `create_example` and asks before calling them, as the permissions say.
- Prompts are slash commands: `/mcp__example__review_examples spelling`.
- Resources are attached with `@`: `@example:example://examples/1`.

To allow tools without asking, add them to the `permissions.allow` list of `.claude/settings.json`, e.g.
`"mcp__example__list_examples"`. Allow only read-only tools there.

### Other agents

The same three facts (URL, `Authorization` header, transport HTTP) in their own files. The key names change between
versions, so check each client's documentation.

| Client           | Where                                    | Shape                                                                         |
|------------------|------------------------------------------|-------------------------------------------------------------------------------|
| Cursor           | `.cursor/mcp.json`, `~/.cursor/mcp.json` | `{"mcpServers": {"example": {"url": "...", "headers": {...}}}}`               |
| VS Code, Copilot | `.vscode/mcp.json`                       | `{"servers": {"example": {"type": "http", "url": "...", "headers": {...}}}}`  |
| Codex CLI        | `~/.codex/config.toml`                   | `[mcp_servers.example]` with `url` and the token from an environment variable |
| Claude Desktop   | its settings, Connectors                 | remote servers by URL                                                         |

### Your own agent

An agent built on an LLM API connects the same way:

- through the MCP SDK of its language (an MCP client with the Streamable HTTP transport, URL and header);
- or through the LLM vendor's MCP connector, if it has one, which calls the server from the vendor's side. Then
  the server must be reachable from the internet, over HTTPS.

## Trying it by hand

```sh
B=http://127.0.0.1:8141
JSON="Content-Type: application/json"
AUTH="Authorization: Bearer $USER_TOKEN"

curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "curl", "version": "1"}}}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 2, "method": "tools/list"}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "hello", "arguments": {"name": "Imre"}}}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "list_examples", "arguments": {"limit": 5}}}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "get_example", "arguments": {"id": "one"}}}'   # isError: id must be an integer
curl -s -H "Authorization: Bearer $TOKEN" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "create_example", "arguments": {"text": "From MCP"}}}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 7, "method": "resources/read", "params": {"uri": "example://service/info"}}'
curl -s -H "$AUTH" -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 8, "method": "prompts/get", "params": {"name": "review_examples", "arguments": {"focus": "spelling"}}}'
curl -i -H "$JSON" $B/mcp -d '{"jsonrpc": "2.0", "id": 9, "method": "ping"}'   # 401
```

The MCP Inspector is a browser UI for any MCP server:

```sh
npx @modelcontextprotocol/inspector
```

Choose "Streamable HTTP", enter `http://127.0.0.1:8141/mcp`, add the header `Authorization: Bearer ...`, and
connect through the Inspector's proxy. A direct connection from the browser sends an `Origin` header, which is
refused unless `allowed_origins` lists the Inspector's address.

## Not included, on purpose

| Not here                                                  | Why, and when to add it                                                          |
|-----------------------------------------------------------|----------------------------------------------------------------------------------|
| server-sent events, sessions                              | every request stands alone; add them for long-running tools that report progress |
| OAuth discovery (`/.well-known/oauth-protected-resource`) | tokens are given by hand like for REST; add it when clients log in by themselves |
| `listChanged` notifications                               | the lists are fixed at compile time                                              |
| resource subscriptions, sampling, elicitation             | not needed by the examples                                                       |
| the full JSON Schema                                      | `Schema` checks what tool inputs use; check other rules in the tool              |
