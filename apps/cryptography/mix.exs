defmodule Cryptography.MixProject do
    use Mix.Project

    def project do
        [
            # Not `:crypto`: that is Erlang/OTP's own application, and two
            # applications with one name cannot be loaded into one VM.
            app: :cryptography,
            version: "1.13.0",
            build_path: "../../_build",
            config_path: "../../config/config.exs",
            deps_path: "../../deps",
            lockfile: "../../mix.lock",
            elixir: "~> 1.19",
            description:
                "Key hierarchy helpers: secure random bytes, and USER_KEK derivation from " <>
                    "password, per-user salt and system pepper with Argon2id, for wrapping DEKs, " <>
                    "and key files.",
            package: package(),
            start_permanent: Mix.env() == :live,
            # Declared per app, not only at the umbrella root: `mix test --cover`
            # runs with each app as the current project, and without this it falls
            # back to Mix's built-in cover tool instead of ExCoveralls.
            test_coverage: [tool: ExCoveralls],
            # test/support/ holds the envelope helpers the tests use, required from
            # test_helper.exs rather than loaded as a test file.
            test_ignore_filters: [~r"^test/support/"],
            deps: deps()
        ]
    end

    defp package do
        [
            name: "setmy_info_cryptography",
            licenses: ["MIT"],
            links: %{"GitHub" => "https://github.com/setmy-info/setmy.info-elixir"},
            files: ["lib", "mix.exs", ".formatter.exs"]
        ]
    end

    # argon2_elixir is the one runtime dependency: Argon2id for USER_KEK. It is
    # a C NIF, so building needs a C compiler and make (also on the CI agent).
    # Randomness and AES-GCM come from OTP's :crypto. `commons` writes the key
    # files (SetmyInfo.Commons.File.Operations.create_file/3).
    defp deps do
        [
            {:formatter, in_umbrella: true, only: [:dev, :test], runtime: false},
            sibling(:commons, :setmy_info_commons),
            {:argon2_elixir, "~> 5.0"},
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
    # by `mix package`), see "Why HEX_BUILD" in the umbrella README. Locally the
    # sibling's source is used, so nothing has to be on Hex first. 1.7: the
    # first commons with hex_to_binary/1 and base64_to_binary/1 (Signing).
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

    def application do
        [
            extra_applications: [:logger, :crypto, :public_key]
        ]
    end
end
