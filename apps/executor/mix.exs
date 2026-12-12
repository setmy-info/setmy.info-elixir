defmodule Executor.MixProject do
    use Mix.Project

    def project do
        [
            app: :executor,
            version: "1.10.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "Runs external commands: argument lists without a shell, timeouts that kill the " <>
                    "whole process group, accepted exit codes, output capture or streaming, " <>
                    "blocking or async. Elixir row of java-exec.",
            package: package(),
            start_permanent: Mix.env() == :live,
            # Declared per app, not only at the umbrella root: `mix test --cover`
            # runs with each app as the current project, and without this it falls
            # back to Mix's built-in cover tool instead of ExCoveralls.
            test_coverage: [tool: ExCoveralls],
            # test/resources/ holds the shell scripts the integration tier runs.
            test_ignore_filters: [~r"^test/resources/"],
            deps: deps()
        ]
    end

    # Explicit file allowlist rather than Hex's default set: this app carries
    # test/resources/ scripts that must never ship to consumers.
    defp package do
        [
            name: "setmy_info_executor",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "mix.exs", ".formatter.exs"]
        ]
    end

    # No runtime dependencies: everything is the standard library (Port,
    # Task, Collectable). In particular no `commons` - nothing in it is needed
    # here, and depending on it would pull yaml_elixir into every consumer.
    # sobelow is declared per app for the reason every other app declares it -
    # see demo_module_a's mix.exs comment.
    defp deps do
        [
            # The umbrella's 4-space `mix format` plugin (apps/formatter): a build
            # tool, so dev/test only - never in releases, never a package
            # requirement. Declared by every app so `mix format` also works with
            # that app as the current project (`cd apps/<name> && mix format`).
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
            {:sbom, "~> 0.10", only: [:dev, :test], runtime: false},
            {:excoveralls, "~> 0.18", only: :test, runtime: false},
            # Also declared here, not only at the umbrella root: each app's
            # test_helper.exs names JUnitFormatter unconditionally, and a root-only
            # dependency is not on the code path when this app is the current
            # project (`cd apps/<name> && mix test`).
            {:junit_formatter, "~> 3.4", only: :test, runtime: false}
        ]
    end

    def application do
        [
            extra_applications: [:logger]
        ]
    end
end
