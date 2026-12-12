defmodule SetmyInfo.Jwt.ExtendedToken do
    @moduledoc """
    A token with the extended, non-RFC claims of setmy.info
    (java-jwt-models: `ExtendedJWTToken`):

    | Field         | Claim | Meaning      |
    |---------------|-------|--------------|
    | `user_id`     | `uid` | User ID      |
    | `roles`       | `rls` | User roles   |
    | `first_name`  | `fnm` | First name   |
    | `middle_name` | `mnm` | Middle name  |
    | `last_name`   | `lnm` | Last name    |

    The standard part is `token`, a `SetmyInfo.Jwt.Token`: composition where
    Java inherited. `SetmyInfo.Jwt`'s functions take either.

        "JWT_FOR_FRONTENDS_SERVICE"
        |> ExtendedToken.new()
        |> Jwt.put_defaults()
        |> Jwt.put(subject: "312121212120000")
        |> ExtendedToken.put(user_id: "#12345", roles: ["ADMINISTRATOR", "USER"])
        |> to_string()
    """

    alias SetmyInfo.Jwt.Token

    @uid "uid"
    @roles "rls"
    @first_name "fnm"
    @middle_name "mnm"
    @last_name "lnm"

    defstruct token: nil,
              user_id: nil,
              roles: nil,
              first_name: nil,
              middle_name: nil,
              last_name: nil

    @type t :: %__MODULE__{
            token: Token.t(),
            user_id: String.t() | nil,
            roles: [String.t()] | nil,
            first_name: String.t() | nil,
            middle_name: String.t() | nil,
            last_name: String.t() | nil
          }

    @doc "A new, empty extended token of the service `service_name`."
    @spec new(String.t()) :: t()
    def new(service_name), do: %__MODULE__{token: Token.new(service_name)}

    @doc "The claim names: `uid`, `rls`, `fnm`, `mnm`, `lnm`."
    @spec claim_names() :: %{atom() => String.t()}
    def claim_names,
        do: %{
            user_id: @uid,
            roles: @roles,
            first_name: @first_name,
            middle_name: @middle_name,
            last_name: @last_name
        }

    @doc "`token` with the extended fields of `fields` set; an unknown field raises `KeyError`."
    @spec put(t(), keyword()) :: t()
    def put(%__MODULE__{} = token, fields) do
        if Keyword.has_key?(fields, :token), do: raise(KeyError, key: :token, term: token)
        struct!(token, fields)
    end

    @doc "The extended claims of `token` (java-jwt-models: `setClaims()`)."
    @spec claims(t()) :: map()
    def claims(%__MODULE__{} = token) do
        %{
            @uid => token.user_id,
            @roles => token.roles,
            @first_name => token.first_name,
            @middle_name => token.middle_name,
            @last_name => token.last_name
        }
    end

    @doc "`extended` filled from parsed claims (java-jwt-models: `populate()`)."
    @spec populate(t(), Token.t(), map()) :: t()
    def populate(%__MODULE__{} = extended, %Token{} = token, claims) do
        %{
            extended
            | token: token,
                user_id: claims[@uid],
                roles: claims[@roles],
                first_name: claims[@first_name],
                middle_name: claims[@middle_name],
                last_name: claims[@last_name]
        }
    end
end

defimpl SetmyInfo.Jwt.Model, for: SetmyInfo.Jwt.ExtendedToken do
    def token(extended), do: extended.token
    def put_token(extended, token), do: %{extended | token: token}
    def claims(extended), do: SetmyInfo.Jwt.ExtendedToken.claims(extended)

    def populate(extended, token, claims),
        do: SetmyInfo.Jwt.ExtendedToken.populate(extended, token, claims)
end

defimpl String.Chars, for: SetmyInfo.Jwt.ExtendedToken do
    def to_string(extended), do: SetmyInfo.Jwt.encode(extended)
end
