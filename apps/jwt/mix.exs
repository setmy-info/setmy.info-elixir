defmodule Jwt.MixProject do
    use Mix.Project

    def project do
        [
            app: :jwt,
            version: "1.13.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "JWT models (RFC 7519): token structs for the standard and extended claims, " <>
                    "named signing services (HS, RS, ES 256/384/512, EdDSA), encoding and verified parsing. " <>
                    "The Elixir row of java-jwt-models.",
            package: package(),
            start_permanent: Mix.env() == :live,
            test_coverage: [tool: ExCoveralls],
            # test/support/ holds the shared test data (Data, as in java-jwt-models),
            # required from test_helper.exs rather than loaded as a test file.
            test_ignore_filters: [~r"^test/support/"],
            deps: deps()
        ]
    end

    defp package do
        [
            name: "setmy_info_jwt",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "mix.exs", ".formatter.exs"]
        ]
    end

    # The signatures are cryptography's (SetmyInfo.Cryptography.Jws, 1.10: the first
    # with it), the base64 of commons; JSON is the standard library's.
    # Joken (on jose) is not used by the code yet: it is the first library to take
    # when JWT/JOSE functionality beyond Jws is needed (see the README, "JWT models").
    defp deps do
        [
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            sibling(:commons, :setmy_info_commons, "~> 1.7"),
            sibling(:cryptography, :setmy_info_cryptography, "~> 1.10"),
            {:joken, "~> 2.6"},
            {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
            {:sbom, "~> 0.10", only: [:dev, :test], runtime: false},
            {:excoveralls, "~> 0.18", only: :test, runtime: false},
            {:junit_formatter, "~> 3.4", only: :test, runtime: false}
        ]
    end

    # An umbrella sibling: `:hex` only while a package is built (HEX_BUILD, set
    # by `mix package`), see "Why HEX_BUILD" in the umbrella README.
    defp sibling(app, hex_package, requirement) do
        hex_build? = System.get_env("HEX_BUILD") not in [nil, ""]
        packaging? = List.first(System.argv()) in ["hex.build", "hex.publish"]

        cond do
            hex_build? ->
                {app, requirement, in_umbrella: true, hex: hex_package}

            # No project yet: this app itself is packaged, it is not loaded as a dependency.
            packaging? and Mix.Project.get() == nil ->
                Mix.raise("Set HEX_BUILD=1, see \"Why HEX_BUILD\" in the umbrella README")

            true ->
                {app, requirement, in_umbrella: true}
        end
    end

    def application do
        [
            extra_applications: [:logger, :crypto, :public_key]
        ]
    end
end
