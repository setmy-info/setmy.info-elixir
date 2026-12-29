defmodule SetmyInfo.Jwt.ExpirationsTest do
    @moduledoc "java-jwt-models' ExpirationsTest: exp, nbf and iat, with one second of leeway."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExpiredError
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.ForbiddenError

    setup do
        %{token: ExtendedToken.new(@service_name)}
    end

    defp parse(token), do: Jwt.parse(ExtendedToken.new(@service_name), to_string(token))
    defp s(date), do: DateTime.to_iso8601(date)

    test "expired token cases 1", %{token: token} do
        # The clock is read once: a second reading may already be in the next second.
        expires_at = Data.now(-10)
        token = Jwt.put(token, expires_at: expires_at)

        assert parse(token) ==
                 {:error, %ExpiredError{message: "The Token has expired on #{s(expires_at)}."}}
    end

    test "expired token cases 2", %{token: token} do
        token =
            Jwt.put(token,
                issued_at: Data.now(-20),
                not_before: Data.now(-20),
                expires_at: Data.now(-10)
            )

        assert {:error, %ExpiredError{}} = parse(token)
    end

    test "expired token cases 3: an old token of the defaults", %{token: token} do
        token = Jwt.put_defaults(token, ~U[2018-03-07 13:00:19Z])
        assert {:error, %ExpiredError{message: message}} = parse(token)
        assert message == "The Token has expired on 2018-03-07T13:15:19Z."

        assert_raise ExpiredError, message, fn ->
            Jwt.parse!(ExtendedToken.new(@service_name), to_string(token))
        end
    end

    test "in future token 1", %{token: token} do
        issued_at = Data.now(10)
        token = Jwt.put(token, issued_at: issued_at, expires_at: Data.now(20))

        assert parse(token) ==
                 {:error, %ForbiddenError{message: "The Token can't be used before #{s(issued_at)}."}}
    end

    test "in future token 2", %{token: token} do
        not_before = Data.now(10)
        token = Jwt.put(token, not_before: not_before, expires_at: Data.now(20))

        assert parse(token) ==
                 {:error,
                  %ForbiddenError{message: "The Token can't be used before #{s(not_before)}."}}
    end

    test "in future token 3", %{token: token} do
        token =
            Jwt.put(token, issued_at: Data.now(10), not_before: Data.now(10), expires_at: Data.now(20))

        assert {:error, %ForbiddenError{}} = parse(token)
    end

    test "active token 1", %{token: token} do
        assert {:ok, _token} = parse(Jwt.put(token, expires_at: Data.now(10)))
    end

    test "active token 2", %{token: token} do
        token =
            Jwt.put(token, issued_at: Data.now(), not_before: Data.now(), expires_at: Data.now(10))

        assert {:ok, _token} = parse(token)
    end

    test "active token 3", %{token: token} do
        assert {:ok, _token} = parse(Jwt.put_defaults(token))
    end

    test "the leeway is one second, judged at the given :now", %{token: token} do
        token =
            Jwt.put(token, expires_at: ~U[2030-01-01 00:00:00Z], not_before: ~U[2029-01-01 00:00:00Z])

        token_string = to_string(token)
        model = ExtendedToken.new(@service_name)

        assert {:ok, _token} = Jwt.parse(model, token_string, now: ~U[2030-01-01 00:00:01Z])

        assert {:error, %ExpiredError{}} =
                 Jwt.parse(model, token_string, now: ~U[2030-01-01 00:00:02Z])

        assert {:ok, _token} = Jwt.parse(model, token_string, now: ~U[2028-12-31 23:59:59Z])

        assert {:error, %ForbiddenError{}} =
                 Jwt.parse(model, token_string, now: ~U[2028-12-31 23:59:58Z])
    end

    test "a token without exp is refused, unlike java-jwt-models", %{token: token} do
        assert parse(token) ==
                 {:error, %ForbiddenError{message: "The Token has no expiration (exp)."}}
    end
end
