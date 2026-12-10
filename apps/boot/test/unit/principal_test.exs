defmodule SetmyInfo.Boot.Security.PrincipalTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Boot.Security.Principal

    describe "from_claims/2" do
        test "takes sub, roles and tenantId by default" do
            claims = %{"sub" => "alice", "roles" => ["user", "admin"], "tenantId" => "t1"}

            assert Principal.from_claims(claims) == %Principal{
                     subject: "alice",
                     roles: ["user", "admin"],
                     tenant_id: "t1",
                     claims: claims
                   }
        end

        test "follows a dotted claim name into nested claims, as Keycloak's realm roles" do
            claims = %{"realm_access" => %{"roles" => ["admin"]}, "org" => %{"tenant" => 42}}

            principal =
                Principal.from_claims(claims,
                    roles_claim: "realm_access.roles",
                    tenant_claim: "org.tenant"
                )

            assert principal.roles == ["admin"]
            assert principal.tenant_id == "42"
        end

        test "missing, empty or malformed claims give no roles and no tenant" do
            for claims <- [
                  %{},
                  %{"roles" => "admin", "tenantId" => ""},
                  %{"roles" => nil, "tenantId" => ["t1"]}
                ] do
                principal = Principal.from_claims(claims)
                assert principal.roles == []
                assert principal.tenant_id == nil
                assert principal.subject == nil
            end
        end

        test "keeps only the roles that are strings" do
            assert Principal.from_claims(%{"roles" => ["user", 1, nil, %{}]}).roles == ["user"]
        end

        test "a path through a value that is not a map finds nothing" do
            assert Principal.from_claims(%{"realm_access" => "x"}, roles_claim: "realm_access.roles").roles ==
                     []
        end
    end

    describe "authorize/2" do
        setup do
            %{principal: %Principal{subject: "alice", roles: ["user"], tenant_id: "t1"}}
        end

        test "no principal is unauthenticated" do
            assert Principal.authorize(nil, ["user"]) == {:error, :unauthenticated}
            assert Principal.authorize(nil, []) == {:error, :unauthenticated}
        end

        test "no roles required lets every principal in", %{principal: principal} do
            assert Principal.authorize(principal, []) == {:ok, principal}
        end

        test "one matching role is enough", %{principal: principal} do
            assert Principal.authorize(principal, ["admin", "user"]) == {:ok, principal}
        end

        test "no matching role is forbidden", %{principal: principal} do
            assert Principal.authorize(principal, ["admin"]) == {:error, :forbidden}
        end
    end
end
