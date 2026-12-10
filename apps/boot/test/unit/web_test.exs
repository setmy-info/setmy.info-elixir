defmodule SetmyInfo.Boot.WebTest do
    use ExUnit.Case, async: true

    import Plug.Conn
    import Plug.Test

    alias SetmyInfo.Boot.Json
    alias SetmyInfo.Boot.Security.Principal
    alias SetmyInfo.Boot.Web

    defp with_principal(principal), do: conn(:get, "/") |> assign(:principal, principal)

    describe "json/3" do
        test "sends the body as JSON with the status" do
            conn = Web.json(conn(:get, "/"), 201, %{id: 1, text: "Tere"})

            assert conn.status == 201
            assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]
            assert JSON.decode!(conn.resp_body) == %{"id" => 1, "text" => "Tere"}
        end
    end

    describe "authorized/3" do
        test "calls the function with the principal that has a role" do
            principal = %Principal{subject: "alice", roles: ["admin"]}
            conn = with_principal(principal)

            assert Web.authorized(conn, ["admin"], fn ^principal -> :called end) == :called
        end

        test "answers 401 without a principal" do
            conn = Web.authorized(with_principal(nil), ["admin"], fn _principal -> flunk("called") end)

            assert conn.status == 401
            assert get_resp_header(conn, "www-authenticate") == ["Bearer"]
        end

        test "answers 403 without the role" do
            conn = with_principal(%Principal{roles: ["user"]})
            conn = Web.authorized(conn, ["admin"], fn _principal -> flunk("called") end)

            assert conn.status == 403
            assert JSON.decode!(conn.resp_body) == %{"error" => "forbidden"}
        end
    end

    describe "changeset_errors/1" do
        test "maps fields to messages with the placeholders filled in" do
            changeset =
                {%{}, %{text: :string, count: :integer, tags: {:array, :string}}}
                |> Ecto.Changeset.cast(%{text: "xxxxxx", count: "many", tags: "x"}, [:text, :count, :tags])
                |> Ecto.Changeset.validate_length(:text, max: 5)
                |> Ecto.Changeset.validate_required([:text])

            assert Web.changeset_errors(changeset) == %{
                     text: ["should be at most 5 character(s)"],
                     count: ["is invalid"],
                     tags: ["is invalid"]
                   }
        end

        test "fills a placeholder whose value is not text" do
            changeset =
                {%{}, %{text: :string}}
                |> Ecto.Changeset.cast(%{}, [:text])
                |> Ecto.Changeset.add_error(:text, "must be %{type}", type: {:array, :string})

            assert Web.changeset_errors(changeset) == %{text: ["must be {:array, :string}"]}
        end
    end

    describe "Json, the codec for Jason style callers" do
        test "encodes and decodes with the stdlib, ignoring options" do
            assert Json.encode!(%{"a" => [1, 2]}, pretty: true) == ~s({"a":[1,2]})
            assert Json.decode(~s({"a":1})) == {:ok, %{"a" => 1}}
            assert {:error, _reason} = Json.decode("{")
            assert Json.decode!(~s([true]), []) == [true]
        end
    end
end
