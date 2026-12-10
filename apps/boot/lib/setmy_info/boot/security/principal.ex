defmodule SetmyInfo.Boot.Security.Principal do
    @moduledoc """
    The authenticated caller, taken from the claims of a verified token: the
    subject (`sub`), the roles and the tenant.

    No registered JWT claim (RFC 7519, IANA registry) carries a tenant, so the
    claim names are configuration, with these defaults:

      * roles: `roles`, a list of strings
      * tenant: `tenantId`, a string (a number is turned into a string)

    A name with dots is a path into nested claims, so Keycloak's realm roles
    are `realm_access.roles`, and a tenant mapped into a nested claim works
    the same way.
    """

    defstruct subject: nil, tenant_id: nil, roles: [], claims: %{}

    @type t :: %__MODULE__{
            subject: String.t() | nil,
            tenant_id: String.t() | nil,
            roles: [String.t()],
            claims: map()
          }

    @doc """
    The principal of `claims`. Options: `:roles_claim` (default `"roles"`)
    and `:tenant_claim` (default `"tenantId"`).
    """
    @spec from_claims(map(), keyword()) :: t()
    def from_claims(claims, opts \\ []) when is_map(claims) do
        %__MODULE__{
            subject: string_or_nil(claims["sub"]),
            tenant_id: string_or_nil(claim(claims, Keyword.get(opts, :tenant_claim, "tenantId"))),
            roles: roles(claim(claims, Keyword.get(opts, :roles_claim, "roles"))),
            claims: claims
        }
    end

    @doc """
    `{:ok, principal}` when `principal` has at least one of `roles` (any
    authenticated principal when `roles` is empty), `{:error, :unauthenticated}`
    for `nil`, `{:error, :forbidden}` otherwise.
    """
    @spec authorize(t() | nil, [String.t()]) :: {:ok, t()} | {:error, :unauthenticated | :forbidden}
    def authorize(nil, _roles), do: {:error, :unauthenticated}
    def authorize(%__MODULE__{} = principal, []), do: {:ok, principal}

    def authorize(%__MODULE__{roles: granted} = principal, roles) do
        if Enum.any?(roles, &(&1 in granted)), do: {:ok, principal}, else: {:error, :forbidden}
    end

    defp claim(claims, name) do
        name
        |> String.split(".")
        |> Enum.reduce_while(claims, fn
            key, %{} = map -> {:cont, Map.get(map, key)}
            _key, _value -> {:halt, nil}
        end)
    end

    defp roles(roles) when is_list(roles), do: Enum.filter(roles, &is_binary/1)
    defp roles(_roles), do: []

    defp string_or_nil(value) when is_binary(value) and value != "", do: value
    defp string_or_nil(value) when is_integer(value), do: Integer.to_string(value)
    defp string_or_nil(_value), do: nil
end
