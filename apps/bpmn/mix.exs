defmodule Bpmn.MixProject do
    use Mix.Project

    def project do
        [
            app: :bpmn,
            version: "1.14.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "Multi-tenant BPMN 2.0 execution on Rodar: process instances, steps and user tasks " <>
                    "persisted in PostgreSQL, stop and continue, drain before a shutdown, Elixir and " <>
                    "CLI (kubectl) workers.",
            package: package(),
            start_permanent: Mix.env() == :live,
            test_coverage: [tool: ExCoveralls],
            deps: deps()
        ]
    end

    # No `mod:`: a library. Its processes (SetmyInfo.Bpmn.Supervisor) are started by
    # the service, through bpmn_starter. :xmerl reads the BPMN extension elements.
    def application do
        [
            extra_applications: [:logger, :crypto, :xmerl]
        ]
    end

    defp package do
        [
            name: "setmy_info_bpmn",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "mix.exs", ".formatter.exs", "README.md"]
        ]
    end

    defp deps do
        [
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            sibling(:executor, :setmy_info_executor),
            {:rodar, "~> 1.4"},
            {:ecto_sql, "~> 3.13"},
            {:postgrex, "~> 0.19"},
            {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
            {:sbom, "~> 0.10", only: [:dev, :test], runtime: false},
            {:excoveralls, "~> 0.18", only: :test, runtime: false},
            {:junit_formatter, "~> 3.4", only: :test, runtime: false}
        ]
    end

    # An umbrella sibling: `:hex` only while a package is built (HEX_BUILD, set
    # by `mix package`), see "Why HEX_BUILD" in the umbrella README.
    defp sibling(app, hex_package) do
        hex_build? = System.get_env("HEX_BUILD") not in [nil, ""]
        packaging? = List.first(System.argv()) in ["hex.build", "hex.publish"]

        cond do
            hex_build? ->
                {app, "~> 1.10", in_umbrella: true, hex: hex_package}

            # No project yet: this app itself is packaged, it is not loaded as a dependency.
            packaging? and Mix.Project.get() == nil ->
                Mix.raise("Set HEX_BUILD=1, see \"Why HEX_BUILD\" in the umbrella README")

            true ->
                {app, "~> 1.10", in_umbrella: true}
        end
    end
end
