defmodule SetmyInfo.Boot.Web do
    @moduledoc """
    Small helpers for `Plug.Router` routes: JSON responses, role checks and
    validation errors.

        get "/api/things" do
            authorized(conn, ["user", "admin"], fn principal ->
                json(conn, 200, Things.list(principal.tenant_id))
            end)
        end
    """

    import Plug.Conn

    alias SetmyInfo.Boot.Security.Principal

    @doc "Sends `body` encoded as JSON with `status`."
    @spec json(Plug.Conn.t(), non_neg_integer(), term()) :: Plug.Conn.t()
    def json(conn, status, body) do
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(status, JSON.encode!(body))
    end

    @doc """
    Calls `fun` with the principal of `conn` (assigned by
    `SetmyInfo.Boot.Security.Authentication`) when it has one of `roles` -
    any authenticated principal when `roles` is empty. Otherwise answers 401
    without a principal and 403 without a role, and `fun` is not called.
    """
    @spec authorized(Plug.Conn.t(), [String.t()], (Principal.t() -> Plug.Conn.t())) :: Plug.Conn.t()
    def authorized(conn, roles, fun) do
        case Principal.authorize(conn.assigns[:principal], roles) do
            {:ok, principal} ->
                fun.(principal)

            {:error, :unauthenticated} ->
                conn
                |> put_resp_header("www-authenticate", "Bearer")
                |> json(401, %{error: "unauthorized"})

            {:error, :forbidden} ->
                json(conn, 403, %{error: "forbidden"})
        end
    end

    @doc """
    The errors of an invalid `Ecto.Changeset` as a map of field to messages,
    with the `%{count}` style placeholders filled in:

        %{"text" => ["can't be blank"]}
    """
    @spec changeset_errors(Ecto.Changeset.t()) :: %{optional(atom()) => [String.t()]}
    def changeset_errors(changeset) do
        Ecto.Changeset.traverse_errors(changeset, fn {message, values} ->
            Enum.reduce(values, message, &fill_placeholder/2)
        end)
    end

    defp fill_placeholder({key, value}, message),
        do: String.replace(message, "%{#{key}}", fn _placeholder -> text(value) end)

    # Values can be tuples ({:array, :string} as a cast type): only text-like
    # ones are written as they are.
    defp text(value) when is_binary(value) or is_atom(value) or is_number(value),
        do: to_string(value)

    defp text(value), do: inspect(value)
end
