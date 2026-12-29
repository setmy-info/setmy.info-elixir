# setmy.info-elixir

Monorepo for Elixir, Erlang modules, libraries, applications and API-s.

A plain **Mix umbrella project**: every app is its own Hex package (the libraries share one version), independently
published to Hex, and
independently deployable as its own OTP release. There is no custom build system on top of Mix — the commands below are
the ones any Elixir developer already knows.

Built from real org precedent: `elixir-start-project/PoC/second` (a full calculator service) and
`elixir-start-project/PoC/first` (an umbrella project built around a dynamic module-loading engine, the ancestor of the
published `elixir-module-loader` hex package) both validate the tooling choices below in this same org.

## Apps

An umbrella project (`apps_path: "apps"`), not a flat single-app repo. In-umbrella deps link automatically, so there is
no workspace-linking problem to solve the way npm/`pip` had to.

- `commons` (Hex `setmy_info_commons`) — the real, reusable library of this repo, Spring Boot style
  layered application configuration. The Elixir row of `clj-commons` and `python-commons` (see "Application
  configuration" below). A library: no supervision tree, no port. Also the HTTP edge helpers every service uses
  (`SetmyInfo.Commons.Web.*`, see "HTTP edge" below), with `plug` as an optional dependency.
- `executor` (Hex `setmy_info_executor`) — runs external commands. The Elixir row of `java-exec`
  (see "Running external commands" below). A library with no dependencies beyond the standard library.
- `cryptography` (Hex `setmy_info_cryptography`) — key hierarchy helpers, secure random bytes and
  `USER_KEK` derivation with Argon2id (see "Key hierarchy" below). Not named `crypto`: that is OTP's own application.
- `jwt` (Hex `setmy_info_jwt`) — JWT models, the Elixir row of
  `java-jwt-models` (see "JWT models" below). Signatures from `cryptography` (`SetmyInfo.Cryptography.Jws`).
- `boot` (Hex `setmy_info_boot`) — the Spring Boot style starter of services (see
  "Services" below). A library: no supervision tree, no port.
- `example_service` — a full stack REST and GraphQL service on `boot`, and the template of new
  services (see "Services" below). Port `8141` (`smi.server.port`), in the Erlang/Elixir block 8140–8149 of hosts-ports.
- `bpmn` (Hex `setmy_info_bpmn`) — a BPMN engine on Rodar, per tenant, persisted in PostgreSQL:
  instances, steps, variables, user tasks, Elixir and CLI workers, a drained stop ([
  `apps/bpmn/README.md`](apps/bpmn/README.md)).
- `bpmn_starter` (Hex `setmy_info_bpmn_starter`) — the Spring Boot style starter of `bpmn` for a
  service on `boot`: its tables, its YAML, its processes and its part in the shutdown ([
  `apps/bpmn_starter/README.md`](apps/bpmn_starter/README.md)).
- `bpmn_service` — the REST API and the pages (tasklist, processes, administration) of `bpmn`,
  PostgreSQL only. Port `8143` ([`apps/bpmn_service/README.md`](apps/bpmn_service/README.md)).

The apps depend on each other as umbrella siblings, so everything is built and run from this checkout, with nothing
pushed to Hex first; the same dependencies become ordinary Hex requirements in the packages (see "Why `HEX_BUILD`"):

```
bpmn_service    → bpmn_starter, bpmn, boot, commons
bpmn_starter    → bpmn, boot
bpmn            → executor
example_service → boot, commons
boot            → cryptography, commons
jwt             → cryptography, commons
cryptography    → commons
```

A service is an OTP application: its `mod:` callback starts a supervision tree with its `Plug.Cowboy` endpoint. Anything
that starts the application gets the endpoint — `iex -S mix`, `mix run --no-halt`, or the release — except the test VM,
where `config/test.exs` turns serving off. In the integration and e2e tiers the test VM runs with `--no-start` anyway,
and the HTTP requests go to the release daemons brought up by the pre steps of `lifecycle.exs` (see "Tests").

## HTTP edge (ADR-0046)

Every endpoint is built by `SetmyInfo.Commons.Web.Endpoint.child_spec(app, plug)` from the app's configuration, and
every pipeline starts with `SetmyInfo.Commons.Web.SecurityHeaders`. Nothing about the edge is in code:

| Setting                             | Where                                                              | Now                                                                     |
|-------------------------------------|--------------------------------------------------------------------|-------------------------------------------------------------------------|
| port                                | `smi.server.port` of the service's `application.yaml`              | 8141 / 8143                                                             |
| bind address                        | `config/config.exs`, `SETMY_INFO_HTTP_BIND` (`config/runtime.exs`) | `127.0.0.1`                                                             |
| timeouts, connection limit          | `config/config.exs` (`protocol_options`, `max_connections`)        | idle 30 s, request 10 s, 100 requests per connection, 1024 connections  |
| HTTPS (TLS 1.3/1.2, strong ciphers) | `config/runtime.exs`, prepared and commented out                   | off: plain HTTP                                                         |
| security headers                    | `SecurityHeaders` plug                                             | `nosniff`, `X-Frame-Options: DENY`, referrer policy; HSTS only on HTTPS |

**Turning HTTPS on** takes two steps, both prepared:

1. Uncomment the HTTPS block at the end of `config/runtime.exs`.
2. Set `SETMY_INFO_TLS_CERTFILE` and `SETMY_INFO_TLS_KEYFILE` (optionally `SETMY_INFO_TLS_CACERTFILE` for the chain).
   On installed machines the lines are already in `machine.env`, commented out; put them in `local.env` or uncomment
   them. The files must be readable by the `microservice` user.

Then the endpoints serve only TLS on their usual ports and send HSTS. A missing variable or certificate file stops the
start, so there is no silent fallback to HTTP. Without the variables, the uncommented block does nothing. The
integration and e2e tiers use `http://`, so keep the certificate variables unset wherever the tests run.

`config/runtime.exs` runs in all three ways an app starts: under Mix, in an OTP release, and installed, where
`smi-elixir-start` reads it before it starts the app.

**Rules for REST endpoints** (ADR-0046), as `example_service`'s router follows them:

- Route with `Plug.Router`, not Phoenix.
- Parse bodies only with `Plug.Parsers` and an explicit `:length` limit, before any route that reads a body:
  `plug(Plug.Parsers, parsers: [:json], json_decoder: JSON, length: 1_000_000)`.
- Never create atoms from request data (no `String.to_atom/1`, no `keys: :atoms`).
- Keep `SecurityHeaders` first in the pipeline, so that error responses carry the headers too.

## Projects made from this template

Every project made from this template is built the same way: the same `mix` commands, gates, CI stages, `make` targets,
Docker, Kubernetes and systemd layout. What they share is one set of files, `@shared_files` of `umbrella.exs`:

| File                     | What                                                                         |
|--------------------------|------------------------------------------------------------------------------|
| `umbrella.exs`           | every alias, test tier, quality gate, report and release; the same file       |
| `config/*.exs`           | the same files, except `config/config.exs` and `config/apps.exs`              |
| `rpm/Makefile`           | the same file; the project's names are in `rpm/project.mk`                    |
| `smi-<project>-start`    | the same script, it knows the project from its own name                       |
| `mix.exs`                | the project's own: name, version, own aliases and dependencies                |
| `config/apps.exs`        | the project's own: the one list of its apps                                   |

A shared file is changed here first. In the other project:

```sh
export SMI_ELIXIR_TEMPLATE_DIR=../setmy.info-elixir   # a checkout of this repository
mix template.check        # fails and names the files that differ
mix template.sync         # copies them from the template
```

How to start a new project: [`docs/new-project.md`](docs/new-project.md).

## Building

```sh
# Getting started
mix clean                 # removes our own compiled apps from _build (all environments); compiled deps stay
mix clean.all             # removes the whole _build (all environments, compiled deps included)
mix clean  
mix deps.get
mix compile
#mix compile --warnings-as-errors
mix test.compile
mix test.unit
mix test.integration
mix format
mix format --check-formatted
mix quality
mix security
mix reports
#mix test                 # unit tier
mix test.e2e
mix package
mix format                # reformat in place - run before every commit
iex -S mix                # the services up; example_service: http://127.0.0.1:8141/

# Upgrading dependencies
mix deps.outdated         # current vs latest of every dependency (mix hex.outdated --all); exits 1 if any is outdated
mix deps.upgrade          # newest versions the mix.exs requirements allow (deps.update --all + deps.unlock --unused)
mix hex.outdated APP      # which requirement holds APP back

```

Everything here runs from the command line and needs no IDE. For IntelliJ IDEA there is one, see
[`docs/idea-setup.md`](docs/idea-setup.md).

`mix deps.upgrade` only moves `mix.lock`, within the requirements. A dependency marked "Update not possible" needs its
requirement raised (e.g. `~> 1.7` → `~> 2.0`) by hand in the `mix.exs` that declares it, then another
`mix deps.upgrade`.
Run `mix quality` and `mix test.all` before committing the new `mix.lock`.

Indentation is **4 spaces**, like the rest of setmy.info (`.editorconfig`). Elixir's formatter has no width option and
always emits 2, so the `formatter` app (`apps/formatter`) is a `mix format` plugin
(`SetmyInfo.Elixir.Formatter.FourSpaces`,
unit tested in `apps/formatter/test/unit/`) that runs the stock formatter and then widens each nesting level to 4 —
alignment
of wrapped continuation lines and the contents of heredocs and multi-line strings are left exactly as they are, and if
widening would change a file's AST the file is left at 2 spaces with a warning rather than corrupted — except under
`FOUR_SPACES_STRICT=1` (CI and the pre-commit hook), where that fallback fails the run so no file can slip through the
gate at 2 spaces. The root and
per-app `.formatter.exs` files list the plugin, so `mix format` and `mix format --check-formatted` both mean the
4-space form everywhere — editors, the pre-commit hook and CI included, and also with a single app as the current
project (every app declares `formatter` as a `dev`/`test`-only dependency, so it is never in a release or a package
requirement).

`mix format` keeps two caches under `_build/dev/.mix/` — the evaluated `.formatter.exs` files and the time of the last
run, so only files changed since then are looked at — and it loads the plugin from the already compiled beam, so an
edited plugin is not recompiled by `mix format` itself. After editing the plugin: compile, clear the caches, reformat:

```sh
mix compile && rm -f _build/dev/.mix/format_timestamp _build/dev/.mix/cached_dot_formatter && mix format
```

Formatting is a **local** concern: `mix format` rewrites the files, and CI only verifies with
`mix format --check-formatted` (a reformat in CI would leave changes in the Jenkins workspace that are never committed,
and the check could then never fail). Turn on format-on-save in your editor (ElixirLS / Lexical both do it), or add a
pre-commit hook:

```sh
printf '#!/bin/sh\nFOUR_SPACES_STRICT=1 mix format --check-formatted\n' > .git/hooks/pre-commit && chmod +x .git/hooks/pre-commit
```

## Application configuration (`commons` / Hex `setmy_info_commons`)

The Elixir row of `clj-commons` (`info.setmy.*`) and `python-commons` (`smi_python_commons.*`), implementing the
architecture index's **"Application configuration"** overload order in full. Clojure is the base implementation -
`config/application.clj` landed 2023-09-07, `application.py` 2023-10-06 as a faithful port of it - so where the two
disagree, Clojure is followed and the choice is stated in the module that makes it.

Module names, function names and argument order are kept one-to-one with both:

| Elixir                                                                           | clj-commons / python-commons        |
|----------------------------------------------------------------------------------|-------------------------------------|
| `SetmyInfo.Commons.Config.Application`                                           | `config.application`                |
| `SetmyInfo.Commons.Config.Constants`                                             | `config.constants`                  |
| `SetmyInfo.Commons.Config.Overrides`                                             | *(new in this row)*                 |
| `SetmyInfo.Commons.Arguments.{Argument,Config,Constants,ParsedArguments,Parser}` | `arguments.*`                       |
| `SetmyInfo.Commons.Environment.Variables`                                        | `environment.variables`             |
| `SetmyInfo.Commons.{Yaml,Json}.Parser`                                           | `yaml.parser`, `json.parser`        |
| `SetmyInfo.Commons.{String,File,Collection}.Operations`                          | `string/file/collection.operations` |

### Overload order

Each layer overrides the one above it:

1. `application.{json,yml,yaml}` from each config path, in order
2. `application-<profile>.{json,yml,yaml}` for each active profile
3. optional files from `SMI_OPTIONAL_CONFIG_FILES`, then from `--smi-optional-config-files`
4. `${ENV_VAR}` placeholders inside those files, resolved *before* parsing, so
   `port: ${PORT}` with `PORT=8080` yields the integer `8080`
5. environment variables - `SMI_SERVER_PORT` overrides `smi.server.port`
6. CLI options - `--smi-server-port 9090` overrides both

```sh
SMI_SERVER_PORT=9090 my_service --smi-profiles dev --smi-server-port 9091
```

Files merge **deeply**. The `smi:` / `SMI_` / `--smi-` prefixes are the index's own table.

### Two deliberate divergences from the older two rows

- **`local` is the default active profile.** Both older rows default to no profile at all. ADR-0041 makes `local` the
  canonical developer-machine environment and ADR-0042 binds profile names to it one-to-one, so it is the only default
  that can be right without being told. Override with `SMI_PROFILES` / `--smi-profiles`, or opt out with
  `default_profiles: []`.
- **Environment and CLI override arbitrary configuration values** (`SetmyInfo.Commons.Config.Overrides`). Neither older
  row implements this layer - both stop at `${ENV_VAR}` substitution plus the four
  `SMI_*` control variables, so the index's documented "environment, then CLI" rows were never actually reached there.
  Only *existing* leaf paths under the `smi` root are overridable, and an override is coerced to the type of the value
  it replaces; see the module's own docs for why inventing keys and allowing every root key are both off by default.

## Running external commands (`executor` / Hex `setmy_info_executor`)

The Elixir row of `java-exec` (`info.setmy.exec.Executor`). One call with keyword options instead of a mutable builder,
`{:ok, result}` / `{:error, error}` instead of exceptions, a `Task` instead of `nonBlocking()` + `waitFor()`:

```elixir
alias SetmyInfo.Executor

{:ok, result} = Executor.run("git", ["status", "--short"], cd: "/srv/repo", timeout: 10_000)
result.output                                          # what the program printed

Executor.run!("make", ["rpms"], timeout: :infinity)    # raises Executor.ExecutionError on failure

task = Executor.async("./long-job.sh", [], cd: "/opt/job")
{:ok, result} = Executor.await(task)

Executor.run("./check.sh", [], success_exit_codes: [0, 1])   # java-exec's setProgramSuccessReturnValue
Executor.run("ping", ["-c", "3", "localhost"], into: IO.stream())   # stream the output as it comes
```

A failure is an `%ExecutionError{reason: ...}` with `:no_command`, `:enoent`, `:eacces`, `:invalid_cd`, `:timeout` or
`:exit_status`, plus the `exit_status` and `output` whenever the program ran. Differences from java-exec, all
deliberate:

- **No shell and no re-parsing.** Java joined the parameters with spaces and parsed them again, so an argument with a
  space became two. Here `args` reach the program exactly as given. For a pipeline, ask for a shell:
  `run("sh", ["-c", "ls | wc -l"])`.
- **A timeout kills the whole process group** (`SIGTERM`, then `SIGKILL` after `kill_timeout:`), so the children of a
  script die with it instead of keeping its output pipe open. Exit status 143, as in java-exec's watchdog test.
- **The output is kept** (`result.output`, or any `Collectable` via `into:`). java-exec discarded it.

The module docs of `SetmyInfo.Executor` have the full option list and the java-exec mapping table.

## Key hierarchy (`cryptography` / Hex `setmy_info_cryptography`)

Envelope encryption: user data is encrypted with a random **DEK**, the DEK is stored only wrapped under a **USER_KEK**,
and the USER_KEK is derived on demand from the user's password, a per-user **salt** and the system **pepper**:

```elixir
alias SetmyInfo.Cryptography

salt = Cryptography.random_bytes(16)          # per user, stored next to the wrapped DEK
dek = Cryptography.srand32()                  # per user, stored only wrapped
user_kek = Cryptography.derive_user_kek(password, salt, pepper)   # 32 raw bytes, never stored
Cryptography.derive_user_kek(password, salt, pepper, length: 64)  # another size (at least 16)
```

`derive_user_kek/4` is `Argon2id(HMAC-SHA256(pepper, NFC(password)), salt)` with RFC 9106's parameters (64 MiB, 3
passes, 4 lanes), all passed explicitly so `config :argon2_elixir` can never change existing keys. Known-answer tests
computed with the reference `argon2` CLI pin the derivation. Wrapping the DEK and encrypting data (AES-256-GCM with a
random nonce and AAD binding the user and the field) are shown end to end in `test/unit/key_hierarchy_test.exs`, with
the helpers in `test/support/envelope.exs`.

The two steps are also functions of their own, for one step at a time (for example with files in between):
`password_hmac(password, pepper)` is the HMAC (32 bytes), `argon2id_kdf(hmac, salt)` the Argon2id, and together they
are `derive_user_kek/4`. `create_file(path, data, mode: 0o600)` of commons' `SetmyInfo.Commons.File.Operations` saves
data as it is into a new file (never overwriting, unless `overwrite: true`) with mode `0600`, as the generated keys
are saved:

```elixir
pepper = File.read!("/secure/pepper.bin")
salt = File.read!("/secure/salt.bin")
kek = password |> Cryptography.password_hmac(pepper) |> Cryptography.argon2id_kdf(salt)
SetmyInfo.Commons.File.Operations.create_file("kek.bin", kek, mode: 0o600)
```

AES-256-GCM wraps the DEK and encrypts data. `aes_256_gcm_encrypt(key, plaintext, aad)` generates a fresh random
96-bit nonce and calls `aes_256_gcm_encrypt_with_nonce(key, nonce, plaintext, aad)`, so both are the same code; the
nonce variant is for known answers and reproducible examples (a key must never see a nonce twice). The result is one
binary envelope, `<<version::8, nonce::binary-12, tag::binary-16, ciphertext::binary>>`;
`aes_256_gcm_decrypt(key, envelope, aad)` returns `{:ok, plaintext}`, or `:error` for every failure (wrong key, wrong
`aad`, tampering, malformed input) without saying which:

```elixir
wrapped_dek_user = Cryptography.aes_256_gcm_encrypt(user_kek, dek, "dek_user_v1")
wrapped_dek_sys = Cryptography.aes_256_gcm_encrypt(system_master_key, dek, "dek_sys_v1")
{:ok, ^dek} = Cryptography.aes_256_gcm_decrypt(system_master_key, wrapped_dek_sys, "dek_sys_v1")
```

Reading data encrypted by `smi-pki-data-encrypt` / `smi-pki-data-encrypt-dir` (DEK under the system master key with
`"dek_sys_v1"`, data with `"data_v1"`; both AADs are options) gives the content as a binary, because it can be text or
anything else. `binary_to_text/1` of `SetmyInfo.Commons.String.Operations` checks that it is UTF-8:

```elixir
{:ok, dek} = Cryptography.unwrap_dek(system_master_key, wrapped_dek_sys)
{:ok, content} = Cryptography.decrypt_data(system_master_key, wrapped_dek_sys, envelope)
{:ok, content} = Cryptography.decrypt_data_file("hello.txt.enc", system_master_key, wrapped_dek_sys)
{:ok, text} = SetmyInfo.Commons.String.Operations.binary_to_text(content)   # :error for non-UTF-8
{:ok, bytes} = SetmyInfo.Commons.String.Operations.text_to_binary(text)     # the reverse, also charlists/chardata
text = SetmyInfo.Commons.String.Operations.binary_to_text!(content)          # ! variants: the value, or ArgumentError
```

`random_bytes/0,1` is the main name for secure random bytes (`:crypto.strong_rand_bytes/1`); `srand/0,1`, `srand32/0`
and `srand64/0` delegate to it. `argon2_elixir` is a C NIF: building needs a C compiler and `make`, also on the CI
agent.

The pepper and master keys are generated once per system into a file, and a salt the same way:

```elixir
Cryptography.generate_pepper_file("/secure/pepper.bin")                       # 32 raw bytes (default)
Cryptography.generate_key_file("/secure/master.hex", format: :hex)            # 64 lower-case hex characters
Cryptography.generate_salt_file("/secure/salt.bin")                           # 32 raw bytes (twice the minimum)
Cryptography.generate_key_file("/secure/other.key", length: 64)               # any size, at least 16
```

The two named functions are `generate_key_file/2` (`generate_master_key_file/2` of 1.2 is deprecated: use
`generate_key_file/2`), which returns `{:ok, path}` or `{:error, reason}`. The file is created new with mode `0600`:
an existing file is never overwritten (`{:error, :eexist}`), because replacing the pepper or a master key makes
everything derived from it or wrapped under it unreadable. A hex file has no trailing newline:
`Base.decode16!(File.read!(path), case: :lower)` gives the bytes back. The tests are in
`test/integration/key_file_test.exs`.

## Services (`boot` / `example_service`)

A Spring Boot like start for REST and GraphQL services on `Plug` (ADR-0046: no Phoenix). `boot` is the part every
service shares; `example_service` uses all of it, from HTTP down to the database, and is what a new service is copied
from.

| Spring Boot                                        | Here                                                                                                       |
|----------------------------------------------------|------------------------------------------------------------------------------------------------------------|
| `application.yaml`, `application-<profile>.yaml`   | `priv/resources/` of the app, `SetmyInfo.Boot.Configuration`                                               |
| `spring.profiles.active`                           | `SMI_PROFILES` / `--smi-profiles`, `local` by default (ADR-0042 names only)                                |
| `${ENV}` in yaml                                   | `${NAME}` placeholders, resolved from the environment; not set or empty: the service does not start        |
| `SERVER_PORT`, `--server.port`                     | `SMI_SERVER_PORT`, `--smi-server-port` (any existing key under `smi`)                                      |
| `spring.datasource.*`                              | `smi.datasource.*`: PostgreSQL, or SQLite where Spring Boot would use H2                                   |
| `spring.liquibase.*` (own user)                    | `smi.migration.datasource.*`, Ecto migrations in `priv/repo/migrations`                                    |
| `@RestController`                                  | `Plug.Router` routes, `SetmyInfo.Boot.Web` helpers                                                         |
| `spring-graphql`                                   | Absinthe at `/graphql`, complexity limited                                                                 |
| springdoc `/v3/api-docs`, `/swagger-ui.html`       | the same paths, `smi.apiDocs.enabled`, `SetmyInfo.Boot.ApiDocs`                                            |
| `spring.graphql.graphiql.enabled`                  | `/graphiql` (GraphQL Playground), `smi.graphql.graphiql.enabled`                                           |
| `src/main/resources/static`                        | `priv/static`, `Plug.Static` with an `only:` allowlist                                                     |
| Thymeleaf templates (escaped `th:text`)            | EEx templates with the escaping engine of `SetmyInfo.Boot.Html`                                            |
| Spring Security resource server (JWT)              | `SetmyInfo.Boot.Security.Authentication`, `Principal.authorize/2`                                          |
| Spring AI MCP server (`@Tool`)                     | `POST /mcp`, `SetmyInfo.Boot.Mcp` - tools, resources, prompts for AI agents ([`docs/mcp.md`](docs/mcp.md)) |
| Actuator `health`, `liveness`, `readiness`, `info` | `/actuator/...`, `SetmyInfo.Boot.Actuator`, public, `info` with git                                        |
| logback console layout                             | `SetmyInfo.Commons.Logging.Formatter`, in every release (`config/runtime.exs`)                             |

Profiles of `example_service`: `local` and `ci` use SQLite (`tmp/example_service-<profile>.db`, relative to the working
directory) and a fixed development JWT secret; `dev`, `test`, `prelive` and `live` use PostgreSQL, with the machine
specific values as placeholders: `EXAMPLE_SERVICE_DB_HOSTNAME`, `EXAMPLE_SERVICE_DB_PASSWORD`,
`EXAMPLE_SERVICE_DB_OWNER_PASSWORD`, `EXAMPLE_SERVICE_JWT_SECRET`. Installed, they go into
`/opt/setmy.info/etc/elixir/example_service.env`, which `setmy-info-elixir@.service` reads for that app only. The start
fails, on purpose, when one of them is not set or empty, or the JWT secret is under 32 bytes. The PostgreSQL database
and its two users (`example_service` for rows, `example_service_owner` for the schema) are created by the database administrator, as for a Spring Boot service.

The JWT secret (`smi.security.jwt.secret`, `SMI_SECURITY_JWT_SECRET` or `EXAMPLE_SERVICE_JWT_SECRET` per profile) is
used exactly as written - the HS256 key is the string's bytes, not base64-decoded. At least 32 bytes, 64 recommended
(over 64 adds nothing: HMAC hashes a longer key down first); the service and whoever signs tokens (`smi-jwt-create`)
need the same string. Make one with (64 characters, only letters, digits and `+ / =`, so no quoting is needed):

```sh
openssl rand -base64 48
```

Encrypted content (`*.enc` of `smi-pki-data-encrypt`, see "Key hierarchy"): `SetmyInfo.Boot.ContentKey.load!/2` unwraps
its DEK at start from `smi.content.masterKey` and `smi.content.wrappedDek`, two base64 values that a service declares
empty in its `application.yaml` and gets from the environment (`SMI_CONTENT_MASTER_KEY`, `SMI_CONTENT_WRAPPED_DEK`).
No key file is read or mounted. The DEK stays in memory, `decrypt/2` opens the envelopes, and `health/1` is an actuator
check. Both keys empty means no content; a wrong key fails the start without showing the value.

Public, without a token: `/actuator/health` (503 `DOWN` when the database does not answer), `/actuator/health/liveness`,
`/actuator/health/readiness`, `/actuator/info` (name, version, git branch and commit of the build, profiles, Elixir,
OTP) and `GET /api/public/hello?name=...`.

Every other caller sends `Authorization: Bearer <JWT>`. `smi.security.jwt.algorithm` is `HS256` (the configured
`secret`) or `EdDSA` (Ed25519, `publicKey` as PEM, hex or base64: the service can verify tokens, not make them). An
EdDSA key pair and a token, with the setmy-info-scripts tools (see `man smi-jwt-create`, also how to check it on
jwt.io):

```sh
smi-pki-generate-signing-keys jwt.priv.bin jwt.pub.bin
smi-pki-signing-public-pem jwt.pub.bin jwt.pub.pem
TOKEN=$(smi-jwt-create --key jwt.priv.bin --expires 100y --sub me --roles admin --tenant t1)
SMI_SECURITY_JWT_ALGORITHM=EdDSA SMI_SECURITY_JWT_PUBLIC_KEY="$(cat jwt.pub.pem)" iex -S mix
```

The claims are
`sub`, `roles` (a list) and `tenantId` - no registered claim carries a tenant, and both names are configuration
(`rolesClaim`, `tenantClaim`; a dotted name such as `realm_access.roles` reads a nested claim, as Keycloak sends them).
A token can be revoked before it expires: `SetmyInfo.Boot.Security.Revocation`, after `Authentication`, refuses every
`jti` listed in `smi.security.jwt.revokedFile` (one per line, `#` comments; read on every request).
Keycloak (RS256, the realm's keys) is a later step. Roles allow the call, the tenant selects the rows: `user` or `admin`
read, `admin` writes, and nobody reads another tenant's rows. An HS256 token for local tries, in `iex -S mix`:

```elixir
SetmyInfo.Boot.Security.Jwt.sign(
    %{"sub" => "me", "roles" => ["admin"], "tenantId" => "t1", "exp" => System.os_time(:second) + 3600},
    SetmyInfo.Boot.Configuration.get(:example_service, "smi.security.jwt.secret")
)
```

```sh
curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" -d '{"text": "Hello"}' http://127.0.0.1:8141/api/examples
curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8141/api/examples
curl -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
     -d '{"query": "{ examples { id text insertedAt } }"}' http://127.0.0.1:8141/graphql
```

### Probe URLs (`example_service`, `local` profile)

Start it with `mix run --no-halt` (or `iex -S mix`). Public, open in a browser or with curl:

| URL                                                                     | Answer                                                                 |
|-------------------------------------------------------------------------|------------------------------------------------------------------------|
| http://127.0.0.1:8141/actuator/health                                   | `UP` with the `db` component, 503 `DOWN` without DB                    |
| http://127.0.0.1:8141/actuator/health/liveness                          | `{"status":"UP"}`                                                      |
| http://127.0.0.1:8141/actuator/health/readiness                         | as `health`                                                            |
| http://127.0.0.1:8141/actuator/info                                     | name, version, git branch and commit, profiles                         |
| http://127.0.0.1:8141/api/public/hello                                  | `{"message":"Hello, World!"}`                                          |
| http://127.0.0.1:8141/api/public/hello?name=Imre                        | `{"message":"Hello, Imre!"}`                                           |
| http://127.0.0.1:8141/swagger-ui.html                                   | Swagger UI: Authorize with the token, then try out                     |
| http://127.0.0.1:8141/v3/api-docs                                       | the OpenAPI 3.1 document                                               |
| http://127.0.0.1:8141/graphiql                                          | GraphQL Playground, HTTP HEADERS `{"Authorization": "Bearer <token>"}` |
| http://127.0.0.1:8141/                                                  | 302 to the static page                                                 |
| http://127.0.0.1:8141/index.html                                        | static example page (HTML, `css/site.css`, `js/app.js`)                |
| http://127.0.0.1:8141/greeting?name=Imre                                | server-side EEx template page                                          |
| http://127.0.0.1:8141/greeting?name=%3Cscript%3Ealert(1)%3C%2Fscript%3E | XSS try: the script is shown as text, never run                        |
| http://127.0.0.1:8141/nothing                                           | 404 `{"error":"not_found"}`                                            |
| http://127.0.0.1:8141/api/examples                                      | 401 without a token                                                    |

With a token. `local` verifies HS256 with the development secret of `application-local.yaml`; the token is made in
the same checkout (it expires in an hour):

```sh
TOKEN=$(mix run --no-start -e 'IO.puts SetmyInfo.Boot.Security.Jwt.sign(%{"sub" => "me", "roles" => ["admin"], "tenantId" => "t1", "exp" => System.os_time(:second) + 3600}, "local-development-only-secret-0123456789")')
USER_TOKEN=$(mix run --no-start -e 'IO.puts SetmyInfo.Boot.Security.Jwt.sign(%{"sub" => "you", "roles" => ["user"], "tenantId" => "t1", "exp" => System.os_time(:second) + 3600}, "local-development-only-secret-0123456789")')
NO_TENANT=$(mix run --no-start -e 'IO.puts SetmyInfo.Boot.Security.Jwt.sign(%{"sub" => "me", "roles" => ["admin"], "exp" => System.os_time(:second) + 3600}, "local-development-only-secret-0123456789")')
```

Or EdDSA, with the setmy-info-scripts tools and the service started with the public key:

```sh
smi-pki-generate-signing-keys jwt.priv.bin jwt.pub.bin
smi-pki-signing-public-pem jwt.pub.bin jwt.pub.pem
#smi-pki-signing-private-pem jwt.priv.bin jwt.priv.pem
SMI_SECURITY_JWT_ALGORITHM=EdDSA SMI_SECURITY_JWT_PUBLIC_KEY="$(cat jwt.pub.pem)" mix run --no-halt
# Create tokens for accessing API
TOKEN=$(smi-jwt-create --key jwt.priv.bin --expires 100y --sub me --roles admin --tenant t1)
USER_TOKEN=$(smi-jwt-create --key jwt.priv.bin --expires 1d --sub you --roles user --tenant t1)
NO_TENANT=$(smi-jwt-create --key jwt.priv.bin --expires 1d --sub me --roles admin)
```

```sh
B=http://127.0.0.1:8141
JSON="Content-Type: application/json"

# Actuator and public
curl -i $B/actuator/health
curl $B/actuator/health/liveness
curl $B/actuator/health/readiness
curl $B/actuator/info
curl "$B/api/public/hello?name=Imre"

# REST
curl -i $B/api/examples                                                        # 401, no token
curl -i -H "Authorization: Bearer not-a-token" $B/api/examples                 # 401, invalid token
curl -i -H "Authorization: Bearer $NO_TENANT" $B/api/examples                  # 403 no_tenant
curl -i -H "Authorization: Bearer $TOKEN" -H "$JSON" -d '{"text": "Hello"}' $B/api/examples   # 201, admin creates
curl -i -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" -d '{"text": "x"}' $B/api/examples  # 403, user cannot
curl -i -H "Authorization: Bearer $TOKEN" -H "$JSON" -d '{"text": ""}' $B/api/examples        # 422, invalid
curl -i -H "Authorization: Bearer $TOKEN" -H "$JSON" -d '{not json' $B/api/examples           # 400
curl -H "Authorization: Bearer $USER_TOKEN" $B/api/examples                    # the tenant's list
curl -H "Authorization: Bearer $USER_TOKEN" $B/api/examples/1                  # one
curl -i -H "Authorization: Bearer $USER_TOKEN" $B/api/examples/999999          # 404

# GraphQL
curl -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" \
     -d '{"query": "{ examples { id text insertedAt } }"}' $B/graphql
curl -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" \
     -d '{"query": "query($id: ID!) { example(id: $id) { id text } }", "variables": {"id": "1"}}' $B/graphql
curl -H "Authorization: Bearer $TOKEN" -H "$JSON" \
     -d '{"query": "mutation { createExample(text: \"From GraphQL\") { id text insertedAt } }"}' $B/graphql
curl -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" \
     -d '{"query": "mutation { createExample(text: \"x\") { id } }"}' $B/graphql     # errors: forbidden
curl -H "$JSON" -d '{"query": "{ examples { id } }"}' $B/graphql                         # errors: unauthenticated

# MCP (AI agents; more, and connecting Claude Code: docs/mcp.md)
curl -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" \
     -d '{"jsonrpc": "2.0", "id": 1, "method": "tools/list"}' $B/mcp
curl -H "Authorization: Bearer $USER_TOKEN" -H "$JSON" \
     -d '{"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "list_examples", "arguments": {}}}' $B/mcp
```

The static page and the template page send a strict Content-Security-Policy (only the service's own scripts, styles
and images, no inline scripts). In templates every `<%= %>` is HTML-escaped: input is always text, in element text and
quoted attributes alike; never put input into `href`, `src`, `<script>` or `style`. ADR-0046 has the rows for both.

Swagger UI, `/v3/api-docs` and `/graphiql` are on in the `local` and `dev` profiles only, 404 elsewhere; switch them
with `SMI_API_DOCS_ENABLED` and `SMI_GRAPHQL_GRAPHIQL_ENABLED`. The pages load their scripts from the jsdelivr CDN,
so the browser needs the internet.

Another profile or port: `SMI_PROFILES=dev`, `SMI_SERVER_PORT=8144` (a free port of the Elixir block).

A new service: copy `apps/example_service` to `apps/<name>`, rename the app, the modules and the
`EXAMPLE_SERVICE_*` placeholders, give it the next free port of the Erlang/Elixir block 8140–8149 (hosts-ports; 8140
serves folders, 8141 is example_service, 8143 bpmn_service), and add
it to `config/apps.exs`, the one list of apps. Its tests follow the three tiers: unit in memory (`Plug.Test`), integration
with the whole service in the test VM on its own port and SQLite file, e2e against its release daemon.

## JWT models (`jwt`)

The Elixir row of `java-jwt-models`, the same models, names and tests, but data and functions apart: a token is a
struct, building it is functions returning new structs, making the string and parsing one are `SetmyInfo.Jwt`'s.

| java-jwt-models                            | `jwt`                                                                                                    |
|--------------------------------------------|----------------------------------------------------------------------------------------------------------|
| `JWTService` (`new`, `init()`, `instance`) | `SetmyInfo.Jwt.Service` (`new/1`, `init!/1`, `instance/1`)                                               |
| `JWTToken`, setters                        | `SetmyInfo.Jwt.Token` struct, `put/2`, `put_claim/3`, `put_defaults/2`                                   |
| `ExtendedJWTToken extends JWTToken`        | `SetmyInfo.Jwt.ExtendedToken` holding a `Token` (`uid`, `rls`, `fnm`, `mnm`, `lnm`)                      |
| overridden `setClaims()` / `populate()`    | the `SetmyInfo.Jwt.Model` protocol                                                                       |
| `token.toString()`                         | `SetmyInfo.Jwt.encode/1`, also `to_string(token)`                                                        |
| `token.parse(string)`                      | `SetmyInfo.Jwt.parse/3` → `{:ok, filled}` / `{:error, %ForbiddenError{} \| %ExpiredError{}}`, `parse!/3` |
| `getClaimAsString(...)` ...                | `SetmyInfo.Jwt.claim_as_string/2` ...                                                                    |

```elixir
alias SetmyInfo.Jwt
alias SetmyInfo.Jwt.{ExtendedToken, Service}

Service.new(
    service_name: "JWT_FOR_FRONTENDS_SERVICE",
    issuer: "Hear And See Systems LLC",
    private_key_file_name: "jwt.priv.bin",
    public_key_file_name: "jwt.pub.bin",
    algorithm_name: "EdDSA",
    expiration_minutes: 15
)
|> Service.init!()

token =
    "JWT_FOR_FRONTENDS_SERVICE"
    |> ExtendedToken.new()
    |> Jwt.put_defaults()
    |> Jwt.put_uuid_jwt_id()
    |> Jwt.put(subject: "312121212120000")
    |> ExtendedToken.put(user_id: "#12345", roles: ["ADMINISTRATOR", "USER"])
    |> to_string()

{:ok, parsed} = Jwt.parse(ExtendedToken.new("JWT_FOR_FRONTENDS_SERVICE"), token)
```

**JWT/JOSE library:** the first library to use for anything JWT or JOSE beyond what `jwt` and
`SetmyInfo.Cryptography.Jws` do (JWE, JWK sets, other claims validation) is [Joken](https://hex.pm/packages/joken),
on [jose](https://hex.pm/packages/jose): the mature, most-used Elixir JWT library, the counterpart of auth0
`java-jwt` under java-jwt-models. It is a dependency of `jwt` already; the models do not use it, they sign with OTP
`:crypto` / `:public_key` through `Jws`. See also ADR-0046, row "JWT (JWS Signatures)".

Algorithms: `HS256`/`HS384`/`HS512` (a secret at least as long as the hash), `RS256`/`RS384`/`RS512` (RSA 2048 bits
or more), `ES256`/`ES384`/`ES512` (P-256/P-384/P-521) and `EdDSA` (Ed25519, the `smi-pki-generate-signing-keys`
files). Keys: PEM, DER or raw. A service with only the public key verifies and cannot sign. Different from
java-jwt-models on purpose: the standard names `RS384`/`RS512` (not `RSA384`/`RSA512`), ES and EdDSA implemented,
short HMAC secrets refused, and a token without `exp` refused.

## Tests

Three tiers, run one by one:

```sh
mix test.unit          # == mix test; the default, fastest tier
mix test.integration
mix test.e2e
mix test.all           # all three in one run
```

Tiers are **ExUnit tags**, not path lists. Each app's `test_helper.exs` ends with
`ExUnit.start(exclude: [:integration, :e2e])`, and every module in `test/integration/` or `test/e2e/` carries the
matching `@moduletag`. That keeps `mix test`'s own umbrella recursion doing the work — adding or removing an app needs
no change anywhere — and makes a bare `mix test` the fast one. The directory split under `test/` is kept for
readability.

### Running exactly one tier, file or test

The tier is chosen by tag, the scope by path (from the umbrella root — Mix maps `apps/<name>/...` to the right app)
and, optionally, a `:line` suffix for one test:

```sh
mix test                                                        # unit tier, every app
mix test apps/example_service/test/unit/cli_test.exs            # unit tier, one file
mix test <file>:<line>                                          # one test, by its first line number

mix pre-integration-test                                        # integration tier needs the instances up
mix test --only integration --no-start                          # every app
mix test apps/example_service/test/integration/service_test.exs --only integration --no-start
mix post-integration-test

mix pre-e2e-test                                                # e2e: the same shape
mix test apps/example_service/test/e2e/server_test.exs --only e2e --no-start
mix post-e2e-test
```

`--only <tag>` is what lets the excluded tier back in for that run, and `--no-start` keeps the test VM from opening
the ports the daemons already hold. A file under `test/integration/` or `test/e2e/` without the matching
`--only` runs nothing ("All tests have been excluded"). The pre and post phases are explained next.

### Integration and e2e run against real running instances

The integration and e2e tiers are **lifecycle phases** in the Maven failsafe sense:

```
pre-integration-test  →  integration-test  →  post-integration-test
pre-e2e-test          →  e2e-test          →  post-e2e-test
```

The umbrella's `umbrella.exs` defines only the phases and their contract: every pre step runs before the tier, every post
step runs after it, and the post steps **always** run — also when the tier fails. **What** the pre and post steps do is
the project's business and is declared in one place, **`lifecycle.exs`**, as a list of steps per phase (a Mix task
invocation as a string, or a function). From the point of view of the tiers and of CI there is only "pre" and "post";
a project built on this umbrella puts whatever its tiers need there — a database, a broker, a mock of a third-party
API, seed data — next to or instead of the current steps.

Currently the steps are `server.start` / `server.stop`: build every deployable app's OTP release for the test env and
start it as a daemon, and stop the daemons again (idempotent). The tiers run with `--no-start`, so the test VM brings
up no second copy on the same port. What the tiers exercise is therefore the **release artifact** — what gets deployed
— not code hosted inside the test runner. `server.start` waits until every port answers, and first stops anything a
previous aborted run left behind.

```sh
mix test.e2e              # == pre-e2e-test, mix test --only e2e --no-start, post-e2e-test
mix pre-e2e-test          # each phase is also a task of its own, for a CI log with one line per step
mix test --only e2e --no-start
mix post-e2e-test
```

`mix test.integration` / `mix test.e2e` / `mix test.all` / `mix coverage` are the bracketed tiers; when one run covers
both tiers, a step shared by their pre (or post) phases runs once.

Inside a release only the release's own app opens its endpoint: a service that depends on another service also starts
it (Mix will not let a `:permanent` app's dependencies be merely loaded), but there it is a library, and a second copy
of its endpoint next to its own release would fail with `:eaddrinuse`. `config/runtime.exs` switches `serve: false` for
every app except `RELEASE_NAME`; under Mix every app serves, except in the test VM (`config/test.exs`).

Every run also writes **JUnit XML**, one file per app *per tier*, to `reports/junit/` (`junit_formatter`, wired in each
app's `test_helper.exs`, directory pinned in `config/test.exs`) — what Jenkins' `junit` step reads. Every `mix test`
run would otherwise write the same file, and a job running tier after tier would hand Jenkins only the last tier's
results, so the file name carries the tier: `mix test.unit` writes `<app>-unit.xml`, `test.integration`
`<app>-integration.xml`, `test.e2e` `<app>-e2e.xml`, and `mix coverage` / `mix reports` `<app>-coverage-run.xml`.

The tier is derived from the invoked task in `config/test.exs`, not passed in by CI: that file is evaluated once, at
Mix boot, before any task or alias runs — umbrella recursion re-applies the result rather than re-evaluating the file —
so an alias could not change it afterwards, but the task name is already in `System.argv()` there. CI therefore sets
nothing, and a developer running `mix test.integration` by hand gets the same file names. `JUNIT_REPORT_FILE` still
overrides it, and a bare `mix test` writes `<app>-test-junit-report.xml`.

`mix test.watch` (`mix_test_watch`) re-runs the unit tier on every save during development.

The three tiers mean three different things, and no test is written twice to fill them:

- `test/unit/` — one module's own logic, in process, nothing started: no files, no environment, no network.
- `test/integration/` — parts wired together. For `example_service` that is its REST and GraphQL API down to the
  database. For `commons` it is the layers one at a time against real config files and a real process environment. For
  `formatter` it is the plugin driven through `Mix.Tasks.Format` over files on disk.
- `test/e2e/` — the whole thing from outside, as it ships. For `example_service` that is real HTTP (`:httpc`) against its
  own **OTP release daemon**. For `formatter` it is `mix format` as a real OS process, which is the only tier that can
  catch a plugin that fails to load. For `commons` it is the library driven as a real application would.

Nothing in ExUnit ties a directory to a tag, so the two could silently disagree — a file dropped in
`test/integration/` without `@moduletag :integration` would join the unit tier, run on every `mix test`, and never be
seen by `mix test.integration`, with the build staying green. **`mix test.tiers`** (part of `mix quality`) is what
makes the layout binding: it fails when a tier directory's file is missing its tag, when a unit file carries one, or
when a test file sits outside the three directories.

`commons` splits its tiers by **ADR-0031's dependency table** rather than by speed: unit tests are in-memory only,
anything reading a config file or an environment variable is integration tier, and the e2e tier drives the whole library
as a real application would (including a scenario-for-scenario port of `python-commons`' `behave` feature,
ExUnit-shaped — see `apps/commons/test/e2e/environment_variables_test.exs` for why no Cucumber runner).

## Quality tooling

```sh
mix quality            # the code quality checks below, in order, as one gate
mix security           # the security checks below (sobelow, audit)
```

| Command                            | Tool                        | What it checks                                            |
|------------------------------------|-----------------------------|-----------------------------------------------------------|
| `mix format --check-formatted`     | Elixir formatter            | formatting                                                |
| `mix compile --warnings-as-errors` | compiler                    | warnings, type errors                                     |
| `mix credo --strict`               | Credo                       | style, consistency, refactoring opportunities             |
| `mix dialyzer`                     | Dialyxir                    | success typing, across the whole umbrella                 |
| `mix xref.cycles`                  | `mix xref`                  | module dependency cycles (none allowed)                   |
| `mix test.tiers`                   | this repo                   | every test file's `@moduletag` matches its tier directory |
| `mix sobelow` (in `mix security`)  | Sobelow                     | static security analysis, per app                         |
| `mix audit` (in `mix security`)    | mix_audit + `mix hex.audit` | dependency vulnerability advisories, retired packages     |

All of them are **gates** — each fails on a finding. Jenkins runs `mix security` **report-only**: its findings are in
the log, but they never fail the build (mix_audit downloads its advisory database on every run, so a newly published
advisory would otherwise turn any build red). The **documents** are produced separately:

```sh
mix reports            # everything below, in one go
```

| Command                   | Tool               | Output                                                                                                                                                                                                                                                             |
|---------------------------|--------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `mix docs`                | ExDoc              | API documentation, `doc/`                                                                                                                                                                                                                                          |
| `mix coverage`            | ExCoveralls        | **test coverage** — every tier (unit, integration, e2e), HTML for people, `cover/excoveralls.html`; the build fails below `minimum_coverage` (90 %, `coveralls.json`)                                                                                              |
| `mix coverage.xml`        | ExCoveralls        | the same as SonarQube generic coverage XML, `cover/excoveralls.xml` (standalone, not part of `mix reports`: ExCoveralls accumulates stats per Mix VM, so two coverage runs in one invocation would double-count)                                                   |
| `mix sbom`                | sbom               | CycloneDX software bill of materials, one per app (each is its own artifact), `reports/sbom/<app>.xml`; `-l prod` scope, with one known leak: the umbrella root's own dev/test toolchain is listed too, because the tool resolves the shared `mix.lock` as a whole |
| `mix security.reports`    | mix_audit, Sobelow | vulnerability reports as JSON, `reports/security/`                                                                                                                                                                                                                 |
| *(part of `mix reports`)* | `mix deps.tree`    | dependency tree, `reports/deps.tree.txt`                                                                                                                                                                                                                           |
| every `mix test*` run     | junit_formatter    | JUnit XML per app per tier, `reports/junit/`                                                                                                                                                                                                                       |
| `mix package`             | Hex                | one tarball per app, in that app's own directory (not part of `mix reports`; it is the packaging step, not a document)                                                                                                                                             |

Notes on the two that are not simply the stock invocation:

- **`mix sobelow`** is an alias for `mix cmd mix sobelow --exit medium`. Sobelow refuses to run against an umbrella root
  ("each application should be scanned separately"), so it is fanned out over `apps/*` with Mix's own `cmd`
  recursion, and it is declared in each app's `deps` rather than at the root — a task's binary only resolves against the
  current project's own dependencies. `--exit medium` gates on medium- and high-confidence findings: reading a
  caller-supplied config path is `commons`' entire job, and Sobelow reports that as a low-confidence
  `Traversal.FileModule` finding. It stays printed; it does not fail the build.
- **`mix coverage`** is `mix coveralls.html --umbrella --include integration --include e2e --no-start`, bracketed by
  the pre and post steps of both tiers (`lifecycle.exs`) like the tiers it runs. `--umbrella` aggregates every app into
  one report at the root, which is also the only place ExCoveralls looks for `coveralls.json` (it reads it from the
  current directory, and per-app runs happen inside `apps/<name>/`). Each app declares
  `test_coverage: [tool: ExCoveralls]` itself — without it, `mix test --cover` silently falls back to Mix's built-in
  cover tool for that app.
- **`coveralls.json` `skip_files`** leaves out what the tiers cannot run: the BPMN modules
  that need PostgreSQL (the engine's stores and runtime, the `bpmn` facade, `bpmn_service`'s router, API and
  application), because the tiers run on SQLite. Everything else of `bpmn`, `bpmn_starter` and `bpmn_service` is
  unit tested: the model, the Rodar engine in memory, the workers, the CLI worker with real commands, the starter's
  configuration. A PostgreSQL tier would take these entries out again.

Two ignore lists, one per audit tool, same discipline — each entry documents why a finding is accepted and when it must
be re-reviewed, never a blanket suppression: `.mix_audit_ignore` for mix_audit, and `hex: [ignore_advisories:]`
in `umbrella.exs` for `mix hex.audit` (Hex's own advisory database is broader, so it can list what mix_audit does not).

## Publishing — one package per app

Every app can be packaged for Hex, but only the libraries `boot`, `commons`, `cryptography`, `executor`, `formatter`
and `jwt` are published; the services are packaged to test the build and never published. From the umbrella root:

```sh
mix package            # build every app's tarball - inspect them first
mix package.publish    # publish boot, commons, cryptography, executor, formatter and jwt to Hex (needs HEX_API_KEY)
```

Both set `HEX_BUILD` for their own subprocesses only (see below) and use `mix hex.publish package` rather than bare
`mix hex.publish`: the bare form also builds docs, and `ex_doc` is declared at the umbrella root only, where an app
directory cannot see it. To work on one app instead, set the variable yourself:

```sh
cd apps/boot
HEX_BUILD=1 mix hex.build
HEX_BUILD=1 mix hex.publish package
```

### Why `HEX_BUILD`

Most apps depend on umbrella siblings (the tree in "Apps"). Hex refuses to package a dependency that carries any
SCM key (`:git`, `:github`, `:path`, `:in_umbrella`) unless it also carries `:hex` naming the published package —
without it, `mix hex.build` stops with *"Dependencies excluded from the package (only Hex packages can be
dependencies)"*.

That `:hex` option cannot simply be left on permanently: it makes Hex resolve the sibling's **own** dependencies from
the registry instead of from its `mix.exs`, so `mix compile` run from inside a dependent app's directory then fails to
compile the sibling. So the option is added only when `HEX_BUILD` is set — see the `sibling/2` helper in
`apps/boot/mix.exs`, which also stops `mix hex.build` with a hint when the variable is missing. Day-to-day development
never sets it.

This is also why `HEX_BUILD` is **not** a CI-wide environment variable: anything that compiles with it set breaks, so
a pipeline that exported it globally would fail on its own `mix compile`. `mix package` and `mix package.publish` set
it in the Mix process and let `mix cmd`'s per-app subprocesses inherit it, which keeps the blast radius inside the two
tasks that actually need it.

## Deploying — one release per app

Each service has its own OTP release:

```sh
MIX_ENV=live mix release example_service
_build/live/rel/example_service/bin/example_service start
```

`mix release.all` builds every one of them for the current `MIX_ENV` (`mix release` requires a name when more than one
release is configured). `commons` has no release: it is a library, consumed as a Hex package, not run.

Mix environments follow **ADR-0041**'s canonical names — `local`, `dev`, `ci`, `test`, `prelive`, `live` — each with its
own `config/<env>.exs`, plus `config/runtime.exs` for values that must come from the environment at boot.

## Docker, docker compose

The image `setmyinfo/setmy-info-elixir` is built the setmy.info way, as the images of setmy-info-docker and the Java
services are: on `setmyinfo/setmy-info-rocky-elixir:latest`, which is a setmy.info machine in a container -
setmy-info-scripts installed (`/opt/setmy.info/bin` on the `PATH`, `smi-include`, `elixir.sh`), Erlang/OTP and
Elixir in `/opt/erlang` and `/opt/elixir`, the user `microservice` and its `/var/opt/setmy.info/microservice`.
The apps go in exactly as the RPM installs them (`/opt/setmy.info/lib/elixir/{modules,config}`) and start the same
way, `smi-elixir-start <app>`, the `ExecStart` of `setmy-info-elixir@<app>.service`.

The SMI Docker steps, in the umbrella root (setmy-info-scripts' `smi-docker-*`, reading `build.sh`):

| Step                 | What                                                                                                                                                        |
|----------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `smi-docker-prepare` | `docker_prepare` of `build.sh`: `make dist`, the live build compiled into `_build/dist` (the installed layout, the same `rpm/Makefile` packs into the RPMs) |
| `smi-docker-build`   | `docker_build` checks `_build/dist`, then `docker build` of `src/main/docker/Dockerfile`: `setmyinfo/setmy-info-elixir:<@version>` and `:latest`            |
| `smi-docker-push`    | pushes both tags to Docker Hub                                                                                                                              |

The apps are compiled on the build machine, as for the RPM, and as the Java images take the jar of `mvn install`: its
`/opt/erlang` and `/opt/elixir` must be the versions of the image (both come from setmy-info-scripts' packages). The
build context is the umbrella root, narrowed by `.dockerignore` to `_build/dist`.

The image carries every app, as the RPM does. The environment of the start script is the one the systemd unit and its
env files give it, each overridable with `-e`:

| Variable               | Image value       | Meaning                                                                           |
|------------------------|-------------------|-----------------------------------------------------------------------------------|
| `SMI_NAME`             | `example_service` | the app the container serves (the unit's instance name); `APP_NAME` of `build.sh` |
| `SMI_PROFILES`         | `live`            | configuration profiles                                                            |
| `SETMY_INFO_HTTP_BIND` | `0.0.0.0`         | the endpoint listens on every interface of the container                          |
| `SETMY_INFO_LOG_LEVEL` | `info`            | log level                                                                         |

```sh
smi-docker-prepare
smi-docker-build                         # setmyinfo/setmy-info-elixir:<version> and :latest
smi-docker-push
docker run --rm -p 8141:8141 -e SMI_PROFILES=local setmyinfo/setmy-info-elixir:latest
docker compose -f src/main/docker/docker-compose.yaml up -d
docker compose -f src/main/docker/docker-compose.yaml logs -f example-service
docker compose -f src/main/docker/docker-compose.yaml down
curl http://127.0.0.1:8141/actuator/health
```

`src/main/docker/docker-compose.yaml` runs `example_service` with the profiles `local,compose`: SQLite in `tmp/` of the
working directory and the development JWT secret, nothing else needed. The `live` profile needs the `EXAMPLE_SERVICE_*`
variables of `application-live.yaml` (PostgreSQL, JWT secret).

## Kubernetes

`src/main/k8s/<environment>/`, one folder per ADR-0041 environment (`local`, `dev`, `ci`, `test`, `prelive`, `live`),
namespace `setmy-info-elixir-<environment>`. The files are numbered in the order they are applied:

| File                                  | What                                                                                                  |
|---------------------------------------|-------------------------------------------------------------------------------------------------------|
| `01-example-service-namespace.yaml`   | the namespace                                                                                         |
| `02-example-service-config-map.yaml`  | `SMI_PROFILES` (`local,k8s` locally, else the environment), `SETMY_INFO_LOG_LEVEL`, the database host |
| `02-example-service-secrets-map.yaml` | `EXAMPLE_SERVICE_*` secrets; `REPLACE_ME` placeholders outside `local`                                |
| `03-example-service-deployment.yaml`  | the image, probes on `/actuator/health/{liveness,readiness}`; 2 replicas in `prelive` and `live`      |
| `04-example-service-service.yaml`     | ClusterIP, port 80 to the container's `http` port                                                     |
| `05-example-service-ingress.yaml`     | Traefik and `example-service.localhost` locally (K3s); NGINX and a placeholder host elsewhere         |

`local` is a single machine K3s, as in springboot-start-project: the image is built with Docker and imported into the
containerd of K3s (`imagePullPolicy: Never`). The other environments pull from Docker Hub.

```sh
smi-docker-prepare && smi-docker-build
docker save setmyinfo/setmy-info-elixir:latest | sudo /usr/local/bin/k3s ctr images import -
kubectl apply -f src/main/k8s/local/
kubectl -n setmy-info-elixir-local rollout status deployment example-service-deployment
echo "127.0.0.1 example-service.localhost" | sudo tee -a /etc/hosts
curl http://example-service.localhost/actuator/health
```

Elsewhere, replace the `REPLACE_ME` values (or create the Secret from the password manager with
`kubectl create secret generic`) and the ingress host first, then `kubectl apply -f src/main/k8s/<environment>/`.

## CI

`Jenkinsfile` is the single CI definition, kept **stage for stage and step for step** in sync with
`jenkinsfile-starter` 1.2.0 — the org's mandatory pipeline structure. No stage is added, renamed or removed, and the
steps sit in the starter's order; only the two things the starter asks a project to do differ: its numbered
learning-example steps are left out, and its `echo` placeholders are replaced by the Mix commands that do the work.
Inspection (pre-build checks ‖ build tools) → Preparation (`mix deps.get`, `mix deps.unlock --check-unused`) → Build →
Publish → Deploy → Tag, with the org's standard branch gating (`master` / `devel*` / `release*` / `hotfix*`), plus the
starter's `pollSCM` trigger and its `quietPeriod` / `disableConcurrentBuilds(abortPrevious: true)` options so a burst
of commits becomes one build of the newest change.

The file is **declarative**, and adds no function to the starter's own `runCommand(String)` — the one helper the
starter needs because `sh` and `bat` are different steps. Where the previous version reached for Groovy, the work now
happens either in a declarative directive or in the build itself:

| Was                                                                  | Is now                                                                  |
|----------------------------------------------------------------------|-------------------------------------------------------------------------|
| `runCommand(Map, String)` building a per-platform environment prefix | the `environment` block, and Mix tasks that set what only they need     |
| `JUNIT_REPORT_FILE` passed per tier by CI                            | derived from the invoked task in `config/test.exs` (see "Tests")        |
| `HEX_BUILD=1` prefixed onto the packaging commands                   | `mix package` / `mix package.publish` set it for their own subprocesses |
| a `publishPackages()` helper wrapping an `if`                        | `when { expression { env.HEX_API_KEY } }` on the Release stage          |
| `MIX_ENV=test mix compile` (Bourne-shell syntax, breaks under `bat`) | `mix test.compile`, whose env comes from `preferred_envs`               |

The Install stage runs `mix clean` before `mix deps.get`: it removes our own compiled apps from every environment of
`_build`, so no umbrella sibling compiled at its old version is left, while the compiled third-party dependencies are
kept and not compiled again. `mix clean.all` removes the whole `_build`. The Build stage runs, each on its
own `mix` line so the log names what failed: `mix compile --warnings-as-errors`, `mix test.compile`, `mix test.unit`,
`mix test.integration`, `mix format --check-formatted`,
`mix quality`, `mix security` (report-only), `mix reports`, `mix test.e2e`, `mix package`. The integration and e2e tiers
bracket themselves with
their own pre and post phases (`lifecycle.exs`), so CI does not invoke those separately.

Formatting is never *done* here. `mix format` rewrites files, and reformatting on the build server would leave changes
in the Jenkins workspace that are never committed — so the check could then never fail. Formatting stays the
developer's own manual step; the build only verifies it, with `mix format --check-formatted` under
`FOUR_SPACES_STRICT=1` (set in the `environment` block).

`post { always }` runs both post phases again for anything a failed tier left behind, feeds `reports/junit/*.xml` to
Jenkins' `junit` step and archives `cover/`, `doc/`, `reports/` and the tarballs. Publish is `master` only — Hex has no
snapshots, a version publishes exactly once, so `devel*` keeps its tarballs as archived artifacts instead. Deploy
builds the releases with `mix release.all --overwrite`, the target `MIX_ENV` coming from a per-stage `environment`
block. No GitHub Actions workflow.

`smi-jenkinsfile -b <branch>` runs the pipeline locally; `develop`, `master` and `hotfix-1` are all verified to select
the stages this section describes.

### Hotfix branches (`hotfix*`)

A `hotfix*` branch — branched from `master`, one fix, quick review — is a first-class branch case. "Quick" is the human
review, never the pipeline: a hotfix runs the exact same Inspection → Build path as every other branch (all test tiers,
quality, packaging), is not published (only `master` publishes to Hex; `devel*` merely archives its tarballs), and
deploys to `test` and `prelive` (`HOTFIX_TO_TEST` / `HOTFIX_TO_PRELIVE`). It never deploys `dev` or `live` and never
tags — merging it to `master` is what does that, through the normal master build.

## Installed software: RPM

The umbrella is installed as its compiled apps (`MIX_ENV=live`), one directory per app like any Erlang
library, and run by the Elixir and Erlang installed on the machine (`/opt/elixir`, `/opt/erlang`), as the
user `microservice` of setmy-info-scripts. No OTP release. The RPMs declare no dependencies. One package per
environment, as in the other
setmy.info projects; the two conflict:

| Package                  | Machines | `machine.env`                           |
|--------------------------|----------|-----------------------------------------|
| `setmy-info-elixir`      | LIVE     | `machine-live.env`: `SMI_PROFILES=live` |
| `setmy-info-elixir-test` | TEST     | `machine-test.env`: `SMI_PROFILES=test` |

`src/main/sh` holds the installed files, relative to `/opt/setmy.info`, as in
setmy-info-scripts. The scripts take the paths from `elixir.sh` of setmy-info-scripts (`SMI_ELIXIR_LIB_DIR`,
`SMI_ELIXIR_MODULES_DIR`), put `/opt/elixir/bin` and `/opt/erlang/bin` first on
the `PATH`, put the modules on the code path with `ERL_LIBS` and run the installed `elixir` with the
build's `sys.config` (`config.exs` + `live.exs`, written by `rpm/Makefile`). A script runs compiled code
(`elixir -e 'Some.Module.main(System.argv())'`) or a `.exs` script (`elixir some-script.exs`) the same way:

```
/opt/setmy.info/lib/elixir/modules/<app>/{ebin,priv}            the apps and their Hex libraries
/opt/setmy.info/lib/elixir/config/sys.config                    the umbrella's configuration
/opt/setmy.info/lib/elixir/config/runtime.exs                   settings from the environment, read at start
/opt/setmy.info/bin/smi-elixir-start                            starts an app: the service's ExecStart
/opt/setmy.info/etc/elixir/elixir.env                           every machine
/opt/setmy.info/etc/elixir/machine.env                          the environment
/opt/setmy.info/etc/elixir/local.env                            this machine, by hand, in no package
/opt/setmy.info/etc/elixir/<app>.env                            the settings of one app, by hand, in no package
/opt/setmy.info/etc/systemd/system/setmy-info-elixir@.service   linked from /etc/systemd/system
/var/opt/setmy.info/elixir                                      working directory
```

- **Services**: `setmy-info-elixir@<app>.service` runs `smi-elixir-start <app>`, which starts `<app>`
  with `-<app> serve true` (in `live.exs` no app serves) and, when set, `-logger level
  $SETMY_INFO_LOG_LEVEL`, then applies `config/runtime.exs` (bind address, HTTPS; see "HTTP edge");
  systemd loads the env files. The unit is sandboxed (no capabilities, read-only system, restricted
  address families and system calls); `MemoryDenyWriteExecute` is left out because the BEAM JIT needs it. `%post`
  enables and restarts the apps in
  `%global services` of the spec, `example_service`. A missing setting fails the start, on purpose: put the database
  and JWT secret, the variables of `application-test.yaml` / `application-live.yaml`, into
  `/opt/setmy.info/etc/elixir/<app>.env`. It also stops and
  disables the services of `%global removed`, the apps of earlier packages.
- **CLI tools**: a module with `main/1` returning the exit status, plus a copy of
  `src/main/sh/bin/smi-example-service` naming it, listed in `%install` and `%files` of both specs. The example itself is
  not installed.

```sh
make                 # mix compile + rpmbuild of both specs, output in ~/rpmbuild/RPMS/<arch> (x86_64, ...)
make deploy-test TEST_HOSTS='one.example.com two.example.com:2222'   # smi-deploy upload + handover
make deploy-live LIVE_HOSTS='live.example.com'                         # the same to LIVE
```

The version is `@version` in the root `mix.exs` (the RPM version) together with the `version:` of every
app (its Hex package version); all of them are bumped at once, like in the other SMI projects, with
`smi-new-version "$(smi-next-version minor)"` (`major`, `minor` or `patch`), or `git next-version minor` for a
git flow feature with the commit and push; `smi-current-version` prints the version. All are from the installed
setmy-info-scripts; the project's `.new-version` includes `src/main/sh/build/.new-version`, which says where the
version is read from and what changes. Hex accepts a version only once, so a master build
that publishes without a new version fails in `mix package.publish`. The `%changelog` entries of the specs are
written by hand. The RPM release is `RELEASE` (Jenkins:
`SMI_RPM_RELEASE=$BUILD_NUMBER`). No machine is named in this repository: the hosts are `TEST_HOSTS` /
`LIVE_HOSTS` on the command line, or the Jenkins job variables `SMI_ELIXIR_TEST_HOSTS` /
`SMI_ELIXIR_LIVE_HOSTS`; without them the Deploy stages deploy nowhere.
