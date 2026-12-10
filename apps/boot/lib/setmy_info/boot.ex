defmodule SetmyInfo.Boot do
    @moduledoc """
    Spring Boot style starter for services on `Plug` (ADR-0046: no Phoenix).
    The pieces a REST or GraphQL service needs, the same in every service of
    the monorepo:

      * `SetmyInfo.Boot.Configuration` - profiled `application.yaml` files from
        the app's `priv/resources`, `${ENV}` placeholders, environment variable
        and CLI overrides (the commons loader, in that order).
      * `SetmyInfo.Boot.Security.Authentication` - a plug that verifies a JWT
        bearer token and assigns a `SetmyInfo.Boot.Security.Principal` with the
        subject, roles and tenant.
      * `SetmyInfo.Boot.Web` - JSON responses and role checks for routes.
      * `SetmyInfo.Boot.Repo` - an Ecto repository for PostgreSQL or SQLite,
        chosen by the profile's configuration, with migrations run under their
        own (owner) credentials, as Liquibase does in Spring Boot.
      * `SetmyInfo.Boot.Json` - the stdlib `JSON` as the codec of libraries
        that expect Jason's interface (`Absinthe.Plug`).

    `example_service` in this umbrella is the worked example and the template
    for a new service.
    """
end
