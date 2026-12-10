# T-00004 — Spring Boot like configuration (`setmy_info_commons`), Hex publishing from Jenkins

Status of the task, code review of what exists, and the steps to make Jenkins build the umbrella and push the packages
to Hex.

## 1. Short answer: it is already implemented

The functionality exists as the umbrella app **`apps/commons`**, Hex package **`setmy_info_commons`**, named the same
way
as `setmy_info_demo_module_a` … `_d` and `setmy_info_formatter`. It is the Elixir port of `clj-commons`
(`info.setmy.config.application`) and `python-commons` (`smi_python_commons.config.application`), with the same module
layout and function names (`find_last_not_none_and_empty`, `merge_maps`, `parse_file_by_type`,
`applications_files_paths_parsing`, `get_config_app_name`, ...).

What it does today, lowest priority first (each layer overrides the one before it):

| # | Layer                                                             | Selected by                                                                               |
|---|-------------------------------------------------------------------|-------------------------------------------------------------------------------------------|
| 1 | `application.{json,yml,yaml}`                                     | config paths: `./resources`, `./test/resources`, `SMI_CONFIG_PATHS`, `--smi-config-paths` |
| 2 | `application-<profile>.{json,yml,yaml}`                           | profiles: default `local`, replaced by `SMI_PROFILES`, then by `--smi-profiles`           |
| 3 | optional extra files (skipped if they don't exist)                | `SMI_OPTIONAL_CONFIG_FILES`, then `--smi-optional-config-files`                           |
| 4 | `${ENV_VAR}` placeholders in those files                          | process environment                                                                       |
| 5 | environment variables, e.g. `SMI_SERVER_PORT` → `smi.server.port` | `SetmyInfo.Commons.Config.Overrides`                                                      |
| 6 | CLI options, e.g. `--smi-server-port 9091`                        | `SetmyInfo.Commons.Config.Overrides`                                                      |

Environment and CLI values are converted to the type of the YAML value they replace (integer, float, boolean,
comma-separated list). The application name comes from `--smi-name`, then `SMI_NAME`, then `application.name`, then
`"default"`.

```elixir
app = SetmyInfo.Commons.load()                      # System.argv(), only the --smi-* options
SetmyInfo.Commons.Config.Application.get(app, ["smi", "server", "port"], 8080)
```

### What was run for this review (2026-12-07, Elixir 1.20.5 / OTP 29)

| Command (as in the Jenkinsfile)                              | Result                                                                     |
|--------------------------------------------------------------|----------------------------------------------------------------------------|
| `mix deps.get`, `mix deps.unlock --check-unused`             | OK                                                                         |
| `mix compile --warnings-as-errors`, `mix test.compile`       | OK                                                                         |
| `mix test.unit`                                              | OK. commons: 56 passed (55 tests + 1 doctest)                              |
| `mix test.integration` (first run, cold)                     | **FAILED**: `demo_module_a did not open port 48101: :econnrefused`. See M6 |
| `mix test.integration` (second run)                          | OK. commons: 34 passed                                                     |
| `mix test.e2e`                                               | OK. commons: 9 passed                                                      |
| `mix format --check-formatted` (with `FOUR_SPACES_STRICT=1`) | OK                                                                         |
| `mix package`                                                | OK. 6 tarballs, incl. `setmy_info_commons-1.0.0.tar`                       |
| `mix quality`                                                | OK (details in Q7)                                                         |
| `mix package.publish`, `make rpms`, deploy stages            | not run (no Hex key, publishing nothing by accident)                       |

The suspected bugs below were checked with a probe script against the real code, not only by reading it.

## 2. Code review — Mandatory

Bugs, or gaps against what this task asks for. These should be fixed before the package goes to Hex.

### M1. A profile file does not always override a default file (wrong overload order)

`Config.Application.applications_files_paths_parsing/4` builds `config_paths × (default files ++ profile files)`,
path first. So a plain `application.yaml` in a **later** path overrides `application-<profile>.yaml` from an **earlier**
path. Probe: `inner/application-live.yaml` has `smi.v: inner-live`, `outer/application.yaml` has
`smi.v: outer-default`, profile `live`. Result `outer-default`. Spring Boot gives `inner-live`.

This is exactly the case `SMI_CONFIG_PATHS=/etc/my-app` creates: one plain `application.yaml` in `/etc` quietly wins
over the packaged `application-live.yaml`.

Spring Boot (2.4 and later): profile-specific files always override non-profile files, whatever their location. Both
reference rows were already fixed this way. python-commons:

```python
combined_by_function_list(self.config_paths, self.default_application_files, "/", is_file) +
combined_by_function_list(self.config_paths, application_profiles_files, "/", is_file) + ...
```

**Fix:** pass default files and profile files separately (the function's clj and python signature has 5 arguments,
the Elixir one has 4), and concatenate `paths × defaults` and then `paths × profiles`. Add the probe case as a test.

### M2. `${ENV_VAR}` placeholders are replaced in the raw text, before YAML parsing

`post_read_function/1` substitutes into the file text, and only then does `YamlElixir` parse it. So the value of an
environment variable becomes YAML syntax. Probe with `password: ${PROBE_PW}` and `port: 8080`:

| `PROBE_PW`                  | Result                                                                      |
|-----------------------------|-----------------------------------------------------------------------------|
| `*secret`                   | the whole file is dropped (`could not be parsed - ignored`, only a warning) |
| `abc #tail`                 | `password: "abc"`, the rest is cut off as a comment                         |
| `x` + newline + `  port: 1` | `password: "x"`, **`port: 1`**: an environment value rewrote another key    |

Passwords and URLs regularly contain `#`, `*`, `&`, `!`, `:` or `{`. Both reference rows moved to resolving
placeholders **after** parsing ("so environment variable values can't change document structure"): they walk string
values only, and for a placeholder that is the whole value they parse that value as a YAML **scalar**, so
`port: ${PORT}` still becomes an integer (`placeholder_scalar_value` / `placeholder-scalar-value`).

**Fix:** port `resolve_placeholders` / `resolve_string_placeholders` / `placeholder_scalar_value` and pass them as
`post_parse_function` (YAML and JSON). Drop the text-level `post_read_function`. Update README item 4, which currently
says placeholders are resolved *before* parsing. Add the three probe values as tests.

### M3. There is no "defaults in code" layer, and ENV or CLI can only change keys that already exist in some YAML file

The architecture index's order starts with **Defaults in code**, and this task needs one variable that can be set
from a code default, YAML, ENV and CLI. Today:

* The only code default is `Application.get(app, path, default)`. It is applied at read time, *after* all layers.
* `Overrides` only looks at leaf paths of the loaded files. Probe: `SMI_ONLY_IN_CODE=from-env` set, key not in any
  YAML, so `get(app, ["smi","only","in","code"], "code-default")` returns `"code-default"`, and the environment is
  ignored without any message.

So a value that is meant to be configurable has to be copied into `application.yaml` just to become overridable, and
its default lives in two places.

Spring Boot equivalent: `SpringApplication.setDefaultProperties(...)` and `@ConfigurationProperties` field defaults.
Relaxed binding binds ENV and CLI to whatever the code declares.

**Fix:** an `opts[:defaults]` map (for example `%{"smi" => %{"server" => %{"port" => 8080}}}`), merged first, below
the files. The override layers then see its leaves, so they are typed and overridable. Keep it in
`applications_files_contents` as a pseudo entry, for example `{:defaults, map}`, so the trace of what was loaded
stays complete. Tests: default only → default; default + YAML → YAML; + ENV → ENV; + CLI → CLI (one key through all
four layers).

### M4. A master build republishes apps whose version did not change, and fails

Publishing by branch is right: every master build is a release (jenkinsfile-starter, "without draft"), and a release
carries a new version, because a published release is immutable. But this repo is an **umbrella**: one master merge
publishes **all** apps. `mix package.publish` runs `hex.publish package --yes` in every app directory. A release that
bumps only `commons` therefore also tries to publish `formatter` at its old, already published
versions. Hex refuses that once the short replace window after the first publish is over (check the current Hex
docs). So the master build turns red unless every app's version is bumped on every release.

**Fix:** keep the branch gating, and make `package.publish` skip apps whose `<package> <version>` is already on Hex.
Check with `mix hex.info <package> <version>`, or
`GET https://hex.pm/api/packages/<package>/releases/<version>`, before `hex.publish`. A release then publishes exactly
the apps whose version was bumped. A hotfix that bumps one app publishes one package. Tags are not an option here,
because the org's ADR `noReleaseByVCSTag.md` speaks against releasing by tag.

Also: if app 3 of 6 fails, apps 1–2 are already published and the job is red. With the skip logic a re-run continues
from where it stopped.

### M5. Demo modules must not be published to hex.pm — DONE

hex.pm is public and permanent: after the short window a package cannot be deleted, only retired. Demo packages there
would be noise under the org's name and would reserve the names for good.

**Done:** `package.publish` in the umbrella `mix.exs` now runs only in `commons` and `formatter`
(`do --app commons --app formatter cmd mix hex.publish package --yes`). `mix package` still builds all six tarballs,
so packaging of the demo apps stays tested in every build. The selection was checked with
`mix do --app commons --app formatter cmd pwd`, which runs in `apps/formatter` and `apps/commons` only.

### M6. Cold-start timeout in `wait_for_port` makes the Jenkins build flaky

**Status: done.** `wait_for_port/2` now waits at least 30 s (150 attempts). Measured locally: a cold start of the four
releases takes about 9 s before the first port answers.

The first `mix test.integration` after a fresh release build failed: `demo_module_a did not open port 48101`. The
second, identical run passed, and so did `test.e2e`. `wait_for_port/2` waits about 10 s in total (50 × 200 ms sleep +
200 ms connect timeout). A cold first boot of four releases on a busy agent takes longer than that. The Jenkinsfile
runs `mix clean` on every build, so every Jenkins build is a cold start, and this will show up as random red builds.

**Fix:** a larger budget (for example 60 s), made configurable (for example `SMI_PORT_WAIT_SECONDS`). When it does time
out, print the tail of `_build/test/rel/<app>/tmp/log/erlang.log.*`.

### M7. Fixed test ports and node names collide with anything else on the build machine

The integration and e2e tiers start release daemons on the fixed ports 48101/48111/48121/48131, and each daemon is a
distributed Erlang node with a fixed short name (`-sname demo_module_a`, and so on). Daemons run detached (`run_erl`),
so they outlive the build that started them. Anything else on the agent that holds one of those ports or
names breaks the tiers:

* the installed software: the RPM's `setmy-info-elixir@<app>.service` uses the same ports as the test daemons
  (`config/config.exs`), so an agent that is also a deploy target, or has the RPM installed, can never run the tiers;
* a daemon orphaned by another build of this repo on the same agent (another branch's workspace), for example after
  the build was killed or its workspace wiped. Nothing can stop it with `bin/<app> stop` once its workspace is gone;
* two branch builds at the same time on one agent: `disableConcurrentBuilds` is per branch job;
* an unrelated service on one of the ports.

**Seen on 2026-12-07:** the Jenkins job `feature/T-00004-like-sb` (agent `linux-0`) failed at `mix test.integration`
after 13 s with `port 48101 of demo_module_a is still in use after stop - something else on it?`. The workspace had
no releases yet ("no release at ..., skipping" for all four apps), so the port was held by something outside this
workspace. Not identified yet. Check on the agent:

```sh
ss -ltnp 'sport = :48101'                  # which process listens (as root, to see other users')
ps -eo pid,user,lstart,args | grep '[d]emo_module'
epmd -names                                # registered Erlang node names
systemctl status 'setmy-info-elixir@*'     # the installed software
```

**Fix options:**

* Immediate: stop whatever holds the port (an orphaned daemon), or keep the RPM services off the build agent.
* `server.start` diagnostics: when the port is still taken, print who holds it (`ss -ltnp`) instead of only "something
  else on it?".
* Code side, complete: test ports separate from the service ports (a different range for `MIX_ENV=test`, or base
  plus an offset from `SMI_TEST_PORT_OFFSET`, which Jenkins can derive from `EXECUTOR_NUMBER`), and a per-workspace
  node name through `RELEASE_NODE` for `server.start` and `server.stop`.
* Jenkins side, for parallel branch builds: `lock(resource: 'setmy-info-elixir-test-ports')` (Lockable Resources)
  around the integration and e2e steps.

## 3. Code review — Good to have

### G1. Profile names are not checked against ADR-0042

Probe: `--smi-profiles prod` is accepted (`profiles_list = ["prod"]`). Then `application-prod.yaml` is simply not
found, and the service runs with the base configuration only, without any message. ADR-0042 allows only `local`,
`dev`, `ci`, `test`, `prelive`, `live`, and says reviews must reject other names. Add `Constants.allowed_profiles/0`
and validate it, at least `Logger.warning`, preferably raise, with an opt-out option for external products' own names.

### G2. No startup trace of what was loaded

Spring Boot logs `The following profiles are active: ...`. Here nothing tells an operator which profiles are active
and which files were merged. The data is already in the struct (`profiles_list`, `applications_files_contents`).
Log one info line: active profiles, loaded files in order, and the names of the ENV and CLI overrides. Never the
values: they can be secrets.

### G3. A missing optional file is skipped silently

That is what this task asks for ("if present then will overwrite values"), but a typo in `SMI_OPTIONAL_CONFIG_FILES`
is invisible, because a missing YAML file reads as `""` and parses to `%{}`. Spring Boot fails on a missing
`spring.config.additional-location` unless it has the `optional:` prefix. Minimum: a warning for a listed optional
file that does not exist (G2's trace covers it). Spring-like: support an `optional:` prefix and fail without it.

### G4. Default config paths fit a source checkout, not an OTP release

`["./resources", "./test/resources"]` are relative to the current working directory. In a release, or under systemd,
the working directory is wherever the unit says. `./test/resources` in the **production** defaults means test fixtures
are loaded if the working directory happens to contain them. The Spring Boot equivalents are `classpath:/`,
`classpath:/config/`, `file:./`, `file:./config/`. The Elixir equivalent of the classpath is the app's `priv` dir:

* default paths: `Application.app_dir(otp_app, "priv")`, then `./config`, then `SMI_CONFIG_PATHS`, then CLI;
* `./test/resources` only through `opts[:config_paths]` in tests.

This is a deliberate divergence from clj and python, so document it in `Constants`.

### G5. No demo app uses `commons`

The library is tested on its own, but none of `demo_module_a` … `_d` reads its configuration through it. So nothing
shows the intended use in a real release (RPM env file → `SMI_PROFILES=live` → `application-live.yaml`). Wire one
app, for example `demo_module_a`, which already has a CLI module: read `smi.server.port` through commons, and add an
e2e test that starts the release with `SMI_SERVER_PORT` set.

### G6. `${VAR:default}` placeholder defaults

Spring placeholders support `${PORT:8080}`. Today an unset variable leaves the literal `${PORT}` in the value (by
design, and both reference rows do the same). A default after the colon is cheap to add once M2 is in, and saves
duplicating defaults between YAML and the environment.

### G7. Jenkinsfile robustness (why a broken build can look different from what really broke)

* `junit 'reports/junit/*.xml'` in `post/always` fails with "No test report files were found" when the build died
  before the tests. That hides the real error. Add `allowEmptyResults: true`.
* `emailext` in `post` needs the Email Extension plugin and a configured SMTP server. Without the plugin the build
  fails with "No such DSL method 'emailext'".
* `mix post-integration-test` / `mix post-e2e-test` in `post/always` fail if `mix deps.get` never ran.
* The dev and prelive "deploy" stages only run `mix release.all` on the agent, so nothing is deployed anywhere, and the
  Tag stage is only `echo`. That is fine as placeholders, but they make it look as if a deploy happened.

### G8. Hex docs are not published

`hex.publish package` deliberately skips docs (`ex_doc` is only a root dependency), so hexdocs.pm shows nothing for
`setmy_info_commons`. Add `{:ex_doc, ..., only: :dev, runtime: false}` to `commons` (and `formatter`), and
`mix hex.publish docs` for the published apps.

### G9. `.properties` files

The architecture index says "**.yaml** overwrites **.properties**". No row (clj, python, Elixir) reads `.properties`,
all three read `.json` instead. Either drop `.properties` from the index, or document the JSON substitution as the
rule.

## 4. Code review — Optional

* **O1.** Multi-document YAML with `spring.config.activate.on-profile`-style activation (`---` sections in one file per
  profile).
* **O2.** Config imports from YAML (`spring.config.import` analog, for example `smi.config.import`).
* **O3.** Typed binding to a struct with validation (`@ConfigurationProperties` analog): declare a struct with defaults
  (that also solves M3), bind and validate, and fail at startup with all errors listed.
* **O4.** A `Config.Provider` for releases, so values from commons can feed `Application` env (`config/runtime.exs`
  style) and libraries can read them the usual Elixir way. Optionally keep the loaded struct in `:persistent_term`
  as a global `Environment`.
* **O5.** List indexes and map keys in overrides (`SMI_HOSTS_0=...`, Spring's `[0]` binding). Today a list is
  replaced whole from a comma-separated string, which covers most needs.
* **O6.** The `smi.a_b` / `smi.a.b` name collision (one variable sets both). It is documented; a warning when both
  exist would be nicer.
* **O7.** A dev/prelive machine env file (`SMI_PROFILES=dev` / `prelive`). Only live and test RPMs ship one today.

## 5. What to do in Hex

1. **Account.** Register at <https://hex.pm/signup> (or `mix hex.user register`), confirm the email, and enable
   two-factor authentication in the dashboard. Add a second owner later (`mix hex.owner add <package> <user>`), so
   the packages don't depend on one person.
2. **Check that the names are free:** <https://hex.pm/packages/setmy_info_commons>, `.../setmy_info_formatter` (the demo
   apps are not published, see M5).
3. **Fix M4 first** (M5 is done). Otherwise a release that bumps only one of the two packages turns the master build
   red.
4. **First publish by hand,** from a machine where you are logged in (`mix hex.user auth`), so the packages exist and
   any surprises happen interactively:
   ```sh
   cd apps/commons   && HEX_BUILD=1 mix hex.publish package
   cd ../formatter   && HEX_BUILD=1 mix hex.publish package
   ```
5. **A key for Jenkins.** Dashboard → *Keys* → generate. Name it, for example `jenkins-setmy-info-elixir`, and give it
   the narrowest permission that can publish: package-scoped to the published packages if offered (they exist after
   step 4), otherwise `api:write`. The CLI equivalent is
   `mix hex.user key generate --key-name jenkins-setmy-info-elixir --permission api:write`. Copy the secret once; Hex
   does not show it again.
6. Hex reads the key from the **`HEX_API_KEY`** environment variable. That is what the Jenkinsfile binds (next
   section). The key is never written into the repository or the job configuration in plain text.
7. **Releasing from then on:** bump `version:` in the app's `mix.exs` (the umbrella `@version` is the RPM version, not
   a Hex version), merge to master, and the pipeline publishes it.

## 6. What to do in Jenkins

### Agent (build node)

* Linux, with **Erlang/OTP and Elixir on the `PATH`** of the Jenkins user. `apps/*/mix.exs` requires Elixir `~> 1.19`.
  Use the same versions as developers (this review used 1.20.5 / OTP 29) and install them under `/opt` (FHS rule of the
  org).
* `git`, `make`, `rpm-build` (`rpmbuild`, `rpm --eval` for `make spec-check` / `make rpms`), and `smi-deploy` in
  `/opt/setmy.info/bin` for the test and live deploy stages.
* `LANG=C.UTF-8` (Elixir warns, and some tools misbehave, without a UTF-8 locale).
* Outbound HTTPS to `hex.pm`, `repo.hex.pm` and `builds.hex.pm` (`mix local.hex`, `mix deps.get`, publishing).
* Free ports 48101/48111/48121/48131 on 127.0.0.1, and no parallel builds of this job on the same agent (M7).

### Plugins

Pipeline, Git, Pipeline: Multibranch, **Credentials Binding** (`withCredentials`), **JUnit**, **Email Extension**
(`emailext` in `post`, plus SMTP under *Manage Jenkins → System*), Lockable Resources (if M7 is solved with `lock`).

### Credential

*Manage Jenkins → Credentials → (preferably the job's folder, not Global) → Add Credentials*:

* Kind: **Secret text**
* Secret: the Hex key from Hex step 5
* ID: **`hex-api-key`** (the Jenkinsfile refers to this exact ID)
* Description: `Hex.pm API key for setmy.info-elixir publishing`

A folder-scoped credential is visible only to the jobs in that folder.

### Job

* New Item → **Multibranch Pipeline**, branch source Git (repository of `setmy.info-elixir`), *Discover branches*,
  build configuration *by Jenkinsfile*, script path `Jenkinsfile`.
* Trigger builds with a webhook, or with *Scan Multibranch Pipeline Triggers*. The `pollSCM` in the Jenkinsfile is
  then redundant (see the comment there).
* The local runner `smi-jenkinsfile -b develop` (used in the earlier review rounds, see `report.md`) is a quick way to
  check the pipeline before Jenkins sees it.

### Turning Hex publishing on (the lines to uncomment)

As in `jenkinsfile-starter`, the Publish stages are gated **by branch only**. This repo follows the starter's
"without draft" flow (1.2.0): master is the release, so `Publish → Release` runs on every `master` build. No extra
flag: the `*_TO_*` flags are for the Deploy stages, not for publishing.

The Hex step is in that stage, commented out. Once the `hex-api-key` credential exists, uncomment these three lines
in `Publish → Release`:

```groovy
// withCredentials([string(credentialsId: 'hex-api-key', variable: 'HEX_API_KEY')]) {
//     runCommand 'mix package.publish'
// }
```

`withCredentials` binds the key for that one step only and masks it in the log. That replaces the earlier
`expression { env.HEX_API_KEY }` gate, which was a non-branch condition and also needed the key as a plain, unmasked
job or global variable. If the lines are uncommented before the credential exists, the stage fails loudly ("Could not
find credentials entry with ID 'hex-api-key'").

Order: Hex steps 1–5 → fix M4 (and M6, M7 for a stable build) → Jenkins credential → uncomment the three lines →
merge to master.

## 7. Open things, problems, possible misunderstandings

* **Q1. Which packages go to hex.pm?** Decided: only `setmy_info_commons` and `setmy_info_formatter` (M5).
  If even those should not be public, the options are a paid Hex organization (private packages) or a self-hosted Hex
  repository (`mix hex.registry build`, served from your own file server); `mix hex.publish` then targets that repo.
* **Q2. Ordering decisions taken from Spring Boot rather than from clj and python** (the task says so): ENV and CLI
  override individual values; profile files beat default files from any path (M1, already fixed in clj and python,
  not yet in Elixir); `local` is the default profile (clj and python default to none). Live and test machines set
  `SMI_PROFILES` in their RPM env files, so the `local` default only applies where nothing is set. A prelive machine
  without such a file would run `local` (O7).
* **Q3. Only keys under `smi:` are overridable by ENV and CLI** (`override_root_keys: ["smi"]`), following the index's
  prefix table (`smi.` / `SMI_` / `--smi-`). Spring Boot binds every key. `override_root_keys: nil` does that here too,
  but then a top-level `name:` picks up whatever `$NAME` is in the shell. Make sure application YAML puts its own
  settings under `smi:`.
* **Q4. Two profile mechanisms.** `MIX_ENV` (build time: `config/{local,dev,ci,test,prelive,live}.exs`) and
  `SMI_PROFILES` (runtime: `application-<profile>.yaml`). ADR-0042 covers both and the names match. Jenkins sets
  `SMI_PROFILES=ci` but builds with `MIX_ENV` test, dev and prelive. That is correct, but confusing for newcomers;
  worth one sentence in the README.
* **Q5. "Version per app" versus "one umbrella version".** The RPM uses the umbrella `@version`, Hex uses each app's
  `version:`. Status: resolved - `smi-new-version` (via `.new-version`) sets the umbrella `@version` and every
  library app's `version:` to the same value (the demo modules keep their own). Before that, master builds republished
  the apps' 1.0.0 and Hex refused it.
* **Q6. Publish order.** Only `commons` and `formatter` are published (M5). Neither needs the other at runtime
  (`formatter` is a dev/test-only dependency of `commons`), so the order and Hex index lag don't matter. They would
  again if a published app ever gets a runtime dependency on another umbrella app.
* **Q7. `mix quality` passed** (format, `compile --warnings-as-errors`, `credo --strict`, dialyzer, xref cycles,
  test tiers, sobelow, audit). Sobelow prints three low-confidence findings in commons: `String.to_atom` in
  `Argument.option_key/1` and `Parser.build_aliases/1`, from developer-declared option names and not user input, and
  `File.read` of a config path, which is the library's job. "No vulnerabilities found", no retired packages.
* **Note on `report.md`:** it holds the earlier review rounds (formatter plugin, lifecycle, Jenkinsfile, commons D1–E6,
  all marked fixed or mitigated). This document does not repeat them. The M1–M3 issues above are new: they come from
  comparing with the *current* clj and python code. Both got their "SB like" fixes on 2026-11-19 (post-parse
  placeholders, profile files after default files), and the Elixir `config/application.ex` was last changed on
  2026-08-31, so the Elixir row never picked them up.
