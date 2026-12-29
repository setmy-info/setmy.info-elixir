# A new project from this template

1. Copy the checkout without `.git`, `_build` and `deps`; `git init`.
2. `mix.exs`: the name and the version. Remove the `package` aliases unless the project publishes to Hex, and add the
   formatter as a Hex dependency: `{:formatter, "~> 1.13", hex: :setmy_info_formatter, only: [:dev, :test], runtime: false}`.
3. Remove the library apps. Take them from Hex instead: `{:boot, "~> 1.13", hex: :setmy_info_boot}`.
4. Rename `apps/example_service`, its modules and its port (the next free one of hosts-ports). The name must be unique
   on a machine: it is the release and the Erlang node name too.
5. `config/apps.exs`: the apps. `coveralls.json`: empty `skip_files`.
6. `rpm/project.mk`, the two `.spec` files, `src/main/sh/bin/smi-<project>-start`, `src/main/sh/etc`: the project name.
7. `build.sh`, `src/main/docker`, `src/main/k8s`: the image and the names.
8. `Jenkinsfile`: the `SMI_<PROJECT>_*_HOSTS` variables, the RPM name; remove `mix package` and the Hex steps.
9. `application-test.yaml` and `application-live.yaml`: give what the machine must provide as `${NAME}` placeholders. The
   service does not start when such a variable is not set or empty.
10. `mix template.check`, then `mix test.all`.
