# What every setmy.info Elixir umbrella has in common - aliases, tiers, gates, reports,
# releases - is umbrella.exs; the apps are listed in config/apps.exs.
Code.require_file("umbrella.exs", __DIR__)

defmodule SetmyInfo.Elixir.MixProject do
    use Mix.Project

    alias SetmyInfo.Elixir.Umbrella

    # The version of the RPMs (rpm/Makefile reads this line). `smi-new-version`
    # sets it and the versions of all apps (their Hex packages) to the same
    # value.
    @version "1.14.0"

    def project do
        Umbrella.project(
            name: "setmy.info-elixir",
            version: @version,
            aliases: aliases(),
            docs: docs()
        )
    end

    def cli, do: Umbrella.cli()

    # This project's own aliases: only the template publishes to Hex.
    defp aliases do
        [
            # Build every app's Hex tarball, and publish them, with HEX_BUILD set for
            # exactly these two runs and nothing else. The variable makes the
            # `sibling/2` of every app add the `:hex` option its siblings need to
            # be packageable - which also makes Hex resolve those siblings' OWN deps from
            # the registry, so anything that COMPILES with it set (a plain `mix compile`, a
            # tier, `mix cmd` over the apps) fails. That is why it is not a CI-wide
            # environment variable: `mix cmd` runs each app as a subprocess, which inherits
            # what is set here, so the blast radius stays inside the alias.
            #
            # `package` builds every app's tarball, the services' too. `package.publish`
            # publishes only the real libraries (boot, commons, cryptography, executor,
            # formatter, jwt): the services are run, not depended on, and must not end up on
            # hex.pm, where a published package cannot be deleted, only retired.
            package: [&hex_build/1, "cmd mix hex.build"],
            "package.publish": [
                &hex_build/1,
                "do --app commons --app cryptography --app executor --app formatter --app jwt --app boot " <>
                    "cmd mix hex.publish package --yes"
            ]
        ]
    end

    defp hex_build(_args), do: System.put_env("HEX_BUILD", "1")

    defp docs do
        [
            main: "readme",
            # Every guide the README links to: a link to a file that is not here is broken in the docs.
            extras: ["README.md", "docs/new-project.md", "docs/idea-setup.md", "docs/mcp.md"],
            source_url: "https://github.com/setmy-info/setmy.info-elixir"
        ]
    end
end
