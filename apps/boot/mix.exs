defmodule Boot.MixProject do
    use Mix.Project

    def project do
        [
            app: :boot,
            version: "1.14.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "Spring Boot style service starter on Plug: profiled YAML configuration, JWT " <>
                    "authentication with roles and tenant, and an Ecto repository for PostgreSQL " <>
                    "or SQLite with migrations under their own credentials.",
            package: package(),
            start_permanent: Mix.env() == :live,
            test_coverage: [tool: ExCoveralls],
            deps: deps()
        ]
    end

    def application do
        [
            extra_applications: [:logger, :crypto]
        ]
    end

    defp package do
        [
            name: "setmy_info_boot",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "mix.exs", ".formatter.exs"]
        ]
    end

    defp deps do
        [
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            sibling(:commons, :setmy_info_commons),
            sibling(:cryptography, :setmy_info_cryptography),
            {:plug, "~> 1.16"},
            {:ecto_sql, "~> 3.13"},
            {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
            {:sbom, "~> 0.10", only: [:dev, :test], runtime: false},
            {:excoveralls, "~> 0.18", only: :test, runtime: false},
            {:junit_formatter, "~> 3.4", only: :test, runtime: false}
        ]
    end

    # An umbrella sibling: `:hex` only while a package is built (HEX_BUILD, set
    # by `mix package`), see "Why HEX_BUILD" in the umbrella README. Hex refuses
    # to package an umbrella dependency without `:hex`, and with `:hex` always on
    # Hex resolves the sibling's own dependencies from the registry, so compiling
    # inside this directory fails. mix.exs files cannot share code: every app with
    # siblings has its own copy of this function.
    #
    # 1.10: the first commons and cryptography with everything boot calls (Signing,
    # Jws, the hex/base64 text functions).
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
