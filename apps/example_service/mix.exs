defmodule ExampleService.MixProject do
    use Mix.Project

    def project do
        [
            app: :example_service,
            version: "1.13.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "Example service and template for new ones: REST and GraphQL down to the database, " <>
                    "JWT roles and tenant, profiled YAML configuration.",
            package: package(),
            start_permanent: Mix.env() == :live,
            test_coverage: [tool: ExCoveralls],
            test_ignore_filters: [~r"^test/support/"],
            deps: deps()
        ]
    end

    def application do
        [
            extra_applications: [:logger],
            mod: {SetmyInfo.ExampleService.Application, []}
        ]
    end

    defp package do
        [
            name: "setmy_info_example_service",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "priv/resources", "priv/repo", "priv/static", "mix.exs", ".formatter.exs"]
        ]
    end

    defp deps do
        [
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            sibling(:commons, :setmy_info_commons),
            sibling(:boot, :setmy_info_boot),
            {:plug_cowboy, "~> 2.7"},
            {:ecto_sql, "~> 3.13"},
            {:postgrex, "~> 0.19"},
            {:ecto_sqlite3, "~> 0.17"},
            {:absinthe, "~> 1.7"},
            {:absinthe_plug, "~> 1.5"},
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
                {app, "~> 1.7", in_umbrella: true, hex: hex_package}

            # No project yet: this app itself is packaged, it is not loaded as a dependency.
            packaging? and Mix.Project.get() == nil ->
                Mix.raise("Set HEX_BUILD=1, see \"Why HEX_BUILD\" in the umbrella README")

            true ->
                {app, "~> 1.7", in_umbrella: true}
        end
    end
end
