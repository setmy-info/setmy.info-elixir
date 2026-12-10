# Review: setmy.info-elixir against ADR-0046 (Elixir libraries and tools)

ADR: `setmy-info.github.io/src/site/markdown/it/architecture/decisions/adr-0046-elixir-tools.md` (status **Draft**;
reviewed as `adr-00465-elixir-tools.md`, renumbered because ADR-0045 was already taken).

## Status of the fixes

| Item                 | Status                                                                                                                                                                                                                                                                                                                       |
|----------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| M1                   | Done: `SetmyInfo.Commons.Web.SecurityHeaders`, first plug of every demo pipeline; checked on the release in demo_module_a's e2e test.                                                                                                                                                                                        |
| M2                   | Done: `SetmyInfo.Commons.Web.Endpoint`. Bind address, timeouts and limits come from config; `SETMY_INFO_HTTP_BIND`. HTTPS is prepared but off: uncomment the block in `config/runtime.exs` and set the certificate variables (README "HTTP edge"). Tested by hand: TLS 1.3 with HSTS served, TLS 1.1 and plain HTTP refused. |
| M3                   | Done as a README rule; the `Plug.Parsers` line with `:length` is prepared, commented out, in each `web.ex`.                                                                                                                                                                                                                  |
| G4                   | Done: unit sandboxing added; the BEAM (JIT, TCP, child processes, `:crypto`) was checked to run under it.                                                                                                                                                                                                                    |
| Section 3            | Done: added to the ADR as rows.                                                                                                                                                                                                                                                                                              |
| Section 4            | Done: number, Context, Notes, Rationale, Consequences, Phoenix, JSON preferred choice.                                                                                                                                                                                                                                       |
| M6 (T-00004)         | Done along the way: the release start wait is now at least 30 s.                                                                                                                                                                                                                                                             |
| G1–G3, G5, G6, O1–O4 | Open. G1 partly: the endpoint and headers are shared now, the four `application.ex`/`web.ex` files remain.                                                                                                                                                                                                                   |

Scope: the umbrella as it is on `develop` (8 apps: `commons`, `cryptography`, `executor`, `formatter`,
`demo_module_a..d`), its `config/`, `mix.exs`, `rpm/` and `src/main/sh/`. `incubation/` is a sandbox and is only
mentioned where it matters. This review was done from scratch and doesn't reuse `docs/T-00004-like-sb.md`.

## Summary

The repository mostly follows the ADR. No library the ADR rejects is in use. Where the repo deviates, it has chosen
the ADR's own alternative and documented the reason in the code:

- the stdlib `JSON` module instead of `Jason`;
- compiled apps under `systemd` instead of `mix release` for installation.

What is missing is mostly HTTP edge hardening. The ADR states those rules for public exposure, and the demo apps
don't need them yet, since they bind to `127.0.0.1` and serve static files only. They need to exist before any app
faces the network.

Several building blocks used here are not in the ADR at all: password hashing and AEAD, external process execution,
and the quality and test tool chain. The ADR should either add them or say explicitly that they are out of its scope.

## 1. Compliance per ADR row

Status: ✅ follows the preferred choice · ☑️ follows the documented alternative · ⚠️ partly · ❌ does not follow · — not
used yet.

| ADR area                                 | ADR preferred choice                                     | In this repo                                                                                                                                                                             | Status                     |
|------------------------------------------|----------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|----------------------------|
| Build & Packaging                        | `mix` + `mix release`                                    | Test releases for the integration and e2e tiers (`mix.exs` `releases/0`). Installed as compiled `ebin` + `sys.config`, started by `elixir` under `systemd` (`rpm/`, `smi-elixir-start`). | ☑️                         |
| HTTP Server & TLS                        | `Plug.Cowboy` with HTTPS/SSL options                     | `Plug.Cowboy`, `scheme: :http`, bound to `127.0.0.1`. No TLS settings, no timeouts.                                                                                                      | ⚠️                         |
| Routing & REST                           | `Plug.Router`                                            | `Plug.Builder` + `Plug.Static`. There is no REST yet.                                                                                                                                    | —                          |
| Security headers, body limits            | `Plug` headers + `Plug.Parsers :length`                  | Neither (no HSTS / `X-Content-Type-Options` / `X-Frame-Options`). No body parsing, so no limit is needed yet.                                                                            | ❌ (headers)               |
| JSON Processing                          | `Jason`                                                  | Stdlib `JSON` (OTP `:json`), the ADR's alternative. The reason is in `commons/json/parser.ex`. `jason` is only a transitive dependency of dev tools.                                     | ☑️                         |
| Data Validation                          | `Ecto.Changeset` (schemaless)                            | Not used. Config values are cast by hand (`String.Operations.to_int/2`...).                                                                                                              | —                          |
| GraphQL                                  | `Absinthe`                                               | Not used.                                                                                                                                                                                | —                          |
| Lifecycle Management                     | OTP `Application` + `Supervisor`                         | Every demo app has an `Application` with a `:one_for_one` supervisor. The executor uses `Task` and ports, not long-lived processes.                                                      | ✅                         |
| Configuration & Profiles                 | `config/runtime.exs` + env variables                     | `config/runtime.exs` (log level, serve flag) + env. Also `commons` Spring Boot style YAML layers (yaml_elixir, `SMI_*`, `--smi-*`).                                                      | ✅ (+ extra layer, see G3) |
| CLI Arguments                            | `OptionParser`                                           | `commons/arguments/parser.ex` wraps `OptionParser`. `DemoModuleA.Cli` matches `argv` by hand.                                                                                            | ✅                         |
| Database / pool / migrations / target DB | `Ecto.Repo`, `DBConnection`, `Ecto.Migrator`, PostgreSQL | Not used.                                                                                                                                                                                | —                          |
| Secondary Formats                        | `yaml_elixir`                                            | `yaml_elixir`. Keys stay strings, with no atom creation (documented in `yaml/parser.ex`).                                                                                                | ✅                         |
| Rate Limiting                            | ETS + `nftables`                                         | Nothing in the app (it is local-only now). The `nftables` configuration project exists separately.                                                                                       | —                          |

## 2. Findings

### Mandatory (before any app is exposed beyond localhost)

**M1. Security headers are missing from the HTTP pipeline.** Every `demo_module_*/web.ex` is
`Plug.RequestId → :index → Plug.Static → :not_found`, with no response headers. The ADR requires HSTS,
`X-Content-Type-Options: nosniff` and `X-Frame-Options`.

- Add one shared plug, for example `SetmyInfo.Commons.Web.SecurityHeaders` (or `Plug.Conn.merge_resp_headers/2` in a
  small module), and put it first in each pipeline.
- A shared module also avoids four copies drifting apart (see G1).
- HSTS only makes sense together with M2.

**M2. There is no TLS or timeout configuration path.** `Plug.Cowboy` is started with `scheme: :http` and only
`port` and `ip`. The ADR says TLS 1.2/1.3, certificate paths and timeouts "must be tightly configured at the edge",
loaded at runtime (Configuration row).

- Make the scheme, `certfile`/`keyfile`, `versions: [:"tlsv1.3", :"tlsv1.2"]`, the bind address and Cowboy's
  `idle_timeout`/`request_timeout`/`max_connections` runtime settings, from `config/runtime.exs` / env.
- Default to the current localhost HTTP.
- The bind address `{127, 0, 0, 1}` is hard-coded in all four `application.ex` files. Exposing an app now requires a
  code change, where it should be a configuration change.

**M3. The rules for `Plug.Parsers` and `Plug.Router` must apply from the first REST endpoint.** Nothing parses
request bodies today. The first endpoint that does must use `Plug.Parsers` with an explicit `:length`, and route
with `Plug.Router`, not `Phoenix.Router`. Put that rule in the README section on adding an app, so it isn't
discovered in review afterwards.

### Good to have

**G1. Duplicate web and application modules.** `demo_module_a..d` carry near-identical `web.ex` and
`application.ex` files that differ only in the app name. Each ADR hardening rule (M1, M2, rate limiting) would
otherwise have to be applied four times. Extract a `use SetmyInfo.Commons.Web.Endpoint, app: :demo_module_a` (or a
function that builds the child spec).

- This adds a `plug` dependency to `commons`, or to a new small `web` library app, which is the cleaner option
  because `commons` is the root library and should not pull in Cowboy.

**G2. The installed form is not `mix release`.** The ADR's preferred choice is a self-contained OTP release with
ERTS. The RPM instead installs compiled apps and depends on `/opt/erlang` and `/opt/elixir` on the target. That is
the ADR's alternative (`mix` + `systemd` hardening), and the unit file does have reasonable hardening
(`NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome`, `PrivateTmp`, non-root user). Two things follow:

- Write down the reason in the README "RPM" section or in the ADR's Consequences. As far as the code shows, the
  reason is that one RPM carries all apps and shares one runtime.
- The `argon2_elixir` NIF ties the RPM to the build machine's architecture and OTP major version. A real
  `mix release` with `include_erts: true` would remove that coupling.

**G3. Two configuration mechanisms.** The ADR names `config/runtime.exs` + env. The repo also has the Spring Boot
style loader in `commons` (`Config.Application`, YAML + `SMI_*` + `--smi-*`). That is consistent with the
"Secondary Formats" row, but the ADR does not say which one an app should use for what.

- Suggested rule: `runtime.exs` for BEAM/OTP and endpoint settings (port, TLS, pool sizes), `commons` config for
  application/business settings.
- Add the rule to the README; ideally the ADR adopts it too.

**G4. More `systemd` sandboxing.** The ADR asks for OS sandboxing when an app is exposed directly. These are cheap
additions to `setmy-info-elixir@.service`:

- `ProtectKernelTunables`, `ProtectKernelModules`, `ProtectControlGroups`;
- `RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX`, `LockPersonality`, `RestrictNamespaces`;
- `CapabilityBoundingSet=`, which is empty because ports 48101+ need no privileges.

`MemoryDenyWriteExecute` must **not** be set: the BEAM JIT needs writable and executable memory.

**G5. Atoms from configuration.** `commons/arguments/argument.ex:51` and `arguments/parser.ex:98` call
`String.to_atom/1` on option names. Those names come from code (the declared `Argument`s), not from users, so this
is safe today. The ADR's atom rule should be stated in the `Argument` moduledoc, so nobody ever builds `Argument`s
from a file or the network.

**G6. The executor and the cryptography helpers have no ADR row.**

- `executor` uses `Port` + `System.cmd("kill", ...)`, which is reasonable, but the ADR should state the rule: no
  shell (`:spawn_executable` only), timeouts are mandatory, and the whole process group is killed.
- `cryptography` uses `argon2_elixir` and `:crypto` AES-256-GCM.

Both are security relevant on a public edge. See section 3.

### Optional if the feature already exists

- **O1. Data validation.** If the config loader or a future API needs typed validation, the ADR prefers schemaless
  `Ecto.Changeset`. Adding `ecto` (without `ecto_sql`) only for that is a reasonable cost. Until then, the hand-written
  casts in `String.Operations` are enough.
- **O2. Rate limiting.** When an app is exposed, ETS (`:write_concurrency`) + `429` in the app, plus `nftables`
  rules from the separate configuration project. The ADR rejects a reverse proxy as a requirement, so the app-level
  limit is not optional at that point.
- **O3. `DemoModuleA.Cli`** matches `argv` by hand, which is fine for three fixed flags. A tool with real options
  should use `commons`' `Arguments.Parser` (`OptionParser`), as the ADR says.
- **O4. Incubation.** `incubation/bpmn` uses `Mix.install` with `rodar`, a library outside the ADR. That is fine for
  a sandbox, but it must not move into `apps/` without an ADR row.

## 3. Things used here that the ADR does not cover

Either add them to the ADR table or state that the ADR covers runtime libraries only.

| Area                       | Used here                                                               | Suggestion for the ADR                                                                               |
|----------------------------|-------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------|
| Password hashing / KDF     | `argon2_elixir` (Argon2id, NIF)                                         | Preferred: `argon2_elixir`. Alternative: `pbkdf2_elixir` (pure Elixir, no NIF, weaker against GPUs). |
| Symmetric encryption       | `:crypto` AES-256-GCM (`crypto_one_time_aead`)                          | Preferred: OTP `:crypto`. No extra dependency; never `:crypto` ECB/CBC without MAC.                  |
| External processes         | `executor` (`Port`, process-group kill)                                 | Preferred: `System.cmd/3` / `Port` with `:spawn_executable`; never `:os.cmd/1` with user input.      |
| Static checks & formatting | `credo`, `dialyxir`, `formatter` (4-space plugin)                       | List as the standard quality gate.                                                                   |
| Security checks            | `sobelow`, `mix_audit` (`mix security`, report-only in CI)              | List; decide whether findings may fail a build (today: report only).                                 |
| Tests & reports            | ExUnit tags (tiers), `excoveralls`, `junit_formatter`, `sbom`, `ex_doc` | List; `sbom` matters for the supply chain at the public edge.                                        |
| Packaging for Hex          | `hex` (libraries only)                                                  | State which apps are libraries (published) and which are services (RPM).                             |

## 4. Remarks on the ADR document itself

- **Number:** the file is `adr-00465-elixir-tools.md`, but the heading says **ADR-0045**. One of them is wrong.
- **Empty sections:** Status is *Draft*, and Notes, Rationale and Consequences are empty (`...`). The rationale
  column of the table carries the reasoning; a short Rationale saying "a minimal, auditable stack with few layers
  between untrusted input and handlers" would do.
- **Typos:** "prferred" in Context; the title says "Ultra-light ADR" twice in effect.
- **Phoenix:** the ADR implicitly rejects Phoenix (Routing row, GraphQL alternative). Say so explicitly in
  Consequences, since that is the decision people will look for.
- **JSON:** with Elixir 1.18+ the stdlib `JSON` module is available everywhere this project runs (`elixir: "~> 1.19"`
  in every app). Consider making it the preferred choice and `Jason` the alternative. This repo has already done so.

## 5. Suggested order of work

1. M2 (runtime TLS, bind address and timeouts), together with G1 (one shared endpoint module), so it is done once.
2. M1 (security headers plug) in that shared module.
3. M3 as a README rule, then G3 and G6 as README text.
4. G4 unit-file hardening, then G2 as a documented decision.
5. Propose the section 3 and section 4 changes to the ADR.
