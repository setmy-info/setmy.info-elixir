# Removing `demo_module_a` … `_d`

Investigation of 2026-12-12: what still holds the four demo apps in the umbrella, what already replaces them, and
what can be moved so they can be deleted. Nothing has been changed or deleted yet.

## Short answer

The demo apps no longer show anything Elixir-specific: the libraries (`commons`, `cryptography`, `executor`,
`formatter`, `jwt`, `boot`) and the deployable `example_service` cover it. They are kept only because a few
deployment examples live nowhere else: the RPM services, the one CLI tool example, a shared comment, and README
examples. Move those, then deleting the demo apps is the cleanup of the lists that name them.

## What still holds them back

| # | What                                                                                                                                                                                                                                                         | Where now                                                                            | What can be done                                                                                                                                           |
|---|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|--------------------------------------------------------------------------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------|
| 1 | **RPM services**: the RPM installs and starts only the demo apps; `example_service` is not packaged at all.                                                                                                                                                  | `rpm/setmy-info-elixir.spec`, `rpm/setmy-info-elixir-test.spec` (`%global services`) | Put `example_service` into `services`. It needs a database on the machine: its live/test profile YAML or env must point at one.                            |
| 2 | **The only CLI tool example**: `SetmyInfo.DemoModuleA.Cli.main/1`, the script `src/main/sh/bin/smi-demo-module-a`, its RPM `%install` / `%files` lines and its unit test.                                                                                    | `demo_module_a`                                                                      | Move it to `example_service`: `SetmyInfo.ExampleService.Cli` + `smi-example-service` (for example `--help`, `--version`, `--health`).                      |
| 3 | **Comments pointing at a demo app**: `apps/commons/mix.exs` and `apps/executor/mix.exs` say "see demo_module_a's mix.exs comment" (why every app declares `formatter`, `sobelow`, `sbom`).                                                                   | `apps/demo_module_a/mix.exs`                                                         | Move that comment to `commons`' or `example_service`'s mix.exs, or to the README.                                                                          |
| 4 | **README and mix.exs examples**: one test file / line (`demo_probe_test.exs`), `mix release demo_module_a`, `cd apps/demo_module_a && HEX_BUILD=1 mix hex.build`, the siblings example in `demo_module_c/mix.exs`.                                           | `README.md`, the release comment in `mix.exs`                                        | Point them at `example_service` and `jwt`. `jwt → cryptography → commons` is a real three-level sibling chain, a better HEX_BUILD example than `c → a, b`. |
| 5 | **Lists that name them**: ports 48101–48131, the app lists in `config/config.exs`, `test.exs`, `live.exs`, `runtime.exs`, `@deployable_apps`, `coveralls.json`, the systemd unit comment, the `apps/demo_module_*` skip in `src/main/sh/build/.new-version`. | config, `mix.exs`, scripts                                                           | Not a reason to keep them: removed together with the apps.                                                                                                 |

## Already covered elsewhere

| Demo apps show                                                   | Covered now by                                                                        |
|------------------------------------------------------------------|---------------------------------------------------------------------------------------|
| Static page serving (`priv/web/index.html`)                      | `example_service`: `Plug.Static` with `index.html`, CSS, JS                           |
| Endpoint integration test (supervision tree started, real HTTP)  | `apps/example_service/test/integration/service_test.exs`                              |
| e2e against the OTP release daemon                               | `apps/example_service/test/e2e/server_test.exs`, same `mix server.start` / stop steps |
| Umbrella sibling dependencies, HEX_BUILD packaging               | `boot → cryptography → commons`, `jwt → cryptography → commons`                       |
| Typed code (`demo_module_b`, full `@spec`) next to untyped (`c`) | Every library has specs; dialyzer runs on all apps                                    |

**Kept as it is:** the rule in `config/runtime.exs` that a release serves only its own app's endpoint, not those of
sibling apps it also starts. It exists because `demo_module_c`'s release contained `a` and `b`; without the demos
nothing tests it, but it stays as a cheap safeguard.

`report.md` and `docs/T-00004-like-sb.md` also name the demo apps; they are records of their time and stay as they are.

## Order of work

1. Move the CLI example into `example_service` (row 2), with its script, RPM lines and test.
2. Put `example_service` into the RPM services, with its database settings (row 1).
3. Move the shared comment and retarget the README / `mix.exs` examples (rows 3, 4).
4. Delete `apps/demo_module_*` and every list entry of row 5; run the unit, integration and e2e tiers.
