defmodule DemoModuleB.MixProject do
    use Mix.Project

    def project do
        [
            app: :demo_module_b,
            version: "1.2.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description: "Module B - the typed worked example: full @spec coverage, Dialyzer-checked.",
            package: package(),
            start_permanent: Mix.env() == :live,
            # Declared per app, not only at the umbrella root: `mix test --cover`
            # runs with each app as the current project, and without this it falls
            # back to Mix's built-in cover tool instead of ExCoveralls.
            test_coverage: [tool: ExCoveralls],
            deps: deps()
        ]
    end

    def application do
        [
            extra_applications: [:logger],
            mod: {SetmyInfo.DemoModuleB.Application, []}
        ]
    end

    # Explicit file allowlist rather than Hex's default set, which sweeps in
    # all of priv/.
    defp package do
        [
            name: "setmy_info_demo_module_b",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "priv/web", "mix.exs", ".formatter.exs"]
        ]
    end

    # sobelow and sbom are declared per app rather than at the umbrella root:
    # sobelow refuses to run against an umbrella root ("each application should
    # be scanned separately") and an SBOM is per artifact, so both always run
    # with a single app as the current project - and a task's binary only
    # resolves against that project's own deps.
    defp deps do
        [
            # The umbrella's 4-space `mix format` plugin (apps/formatter): a build
            # tool, so dev/test only - never in releases, never a package
            # requirement. Declared by every app so `mix format` also works with
            # that app as the current project (`cd apps/<name> && mix format`).
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            # The HTTP endpoint and its security headers (SetmyInfo.Commons.Web.*).
            sibling(:commons, :setmy_info_commons),
            {:plug_cowboy, "~> 2.7"},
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

    # An umbrella sibling: `:hex` only while a package is built (HEX_BUILD, set
    # by `mix package`), see "Why HEX_BUILD" in the umbrella README and the
    # longer version of this function in demo_module_c's mix.exs.
    defp sibling(app, hex_package) do
        if System.get_env("HEX_BUILD") not in [nil, ""],
            do: {app, "~> 1.0", in_umbrella: true, hex: hex_package},
            else: {app, "~> 1.0", in_umbrella: true}
    end
end
