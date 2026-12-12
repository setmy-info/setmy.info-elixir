defprotocol SetmyInfo.Jwt.Model do
    @moduledoc """
    What a token model is to `SetmyInfo.Jwt`: its standard part (a
    `SetmyInfo.Jwt.Token`), its own claims, and how it is filled from parsed
    claims. In java-jwt-models a subclass overrode `setClaims()` and
    `populate()`; here a struct implements this protocol.

        defimpl SetmyInfo.Jwt.Model, for: MyToken do
            def token(model), do: model.token
            def put_token(model, token), do: %{model | token: token}
            def claims(model), do: %{"tid" => model.tenant_id}
            def populate(model, token, claims), do: %{model | token: token, tenant_id: claims["tid"]}
        end
    """

    @doc "The standard part of `model`."
    @spec token(t()) :: SetmyInfo.Jwt.Token.t()
    def token(model)

    @doc "`model` with the standard part `token`."
    @spec put_token(t(), SetmyInfo.Jwt.Token.t()) :: t()
    def put_token(model, token)

    @doc "The model's own claims, beyond the standard ones (`nil` values are left out)."
    @spec claims(t()) :: map()
    def claims(model)

    @doc "`model` filled from a parsed `token` and all its verified `claims`."
    @spec populate(t(), SetmyInfo.Jwt.Token.t(), map()) :: t()
    def populate(model, token, claims)
end

defimpl SetmyInfo.Jwt.Model, for: SetmyInfo.Jwt.Token do
    def token(token), do: token
    def put_token(_token, token), do: token
    def claims(_token), do: %{}
    def populate(_token, token, _claims), do: token
end

defimpl String.Chars, for: SetmyInfo.Jwt.Token do
    def to_string(token), do: SetmyInfo.Jwt.encode(token)
end
