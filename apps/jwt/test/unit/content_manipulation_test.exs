defmodule SetmyInfo.Jwt.ContentManipulationTest do
    @moduledoc "java-jwt-models' ContentManipulationTest: a changed payload breaks the signature."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.ForbiddenError

    # {"typ":"JWT","alg":"HS256"}
    @header "eyJ0eXAiOiJKV1QiLCJhbGciOiJIUzI1NiJ9"
    # Expire date changed to: 4102444800 (01.01.2100 00:00:00)
    @payload_expire_date_changed "eyJzdHJpbmdDbGFpbSI6InNvbWV0aGluZyIsInN1YiI6InN1YmplY3QiLCJpc3MiOiJIZWFyIEFuZCBTZWUgU3lzdGVtcyBMTEMiLCJkb3VibGVDbGFpbSI6MS4yLCJzc24iOiIzMTIxMjEyMTIxMjAwMDAiLCJpbnRDbGFpbSI6MTIzLCJ1aWQiOiIjMTIzNDUiLCJhdWQiOlsiSGVsbG8iLCJXb3JsZCIsImF1ZGllbmNlIl0sImRhdGVDbGFpbSI6MTU0NTk4NDkwMCwibmJmIjoxNTQ1OTgzMTAwLCJsb25nQ2xhaW0iOjEyMywiYm9vbGVhbkNsYWltIjp0cnVlLCJybHMiOlsiQURNSU5JU1RSQVRPUiIsIlVTRVIiXSwiZXhwIjo0MTAyNDQ0ODAwLCJpYXQiOjE1NDU5ODMxMDAsImp0aSI6ImFmYWQ4MjEyLTI3ZGEtNDZjZC1hOTBiLWNlN2MyNTAyYjk1MyJ9"
    # uid changed to #54321
    @payload_user_id_uid_changed "eyJzdHJpbmdDbGFpbSI6InNvbWV0aGluZyIsInN1YiI6InN1YmplY3QiLCJpc3MiOiJIZWFyIEFuZCBTZWUgU3lzdGVtcyBMTEMiLCJkb3VibGVDbGFpbSI6MS4yLCJzc24iOiIzMTIxMjEyMTIxMjAwMDAiLCJpbnRDbGFpbSI6MTIzLCJ1aWQiOiIjNTQzMjEiLCJhdWQiOlsiSGVsbG8iLCJXb3JsZCIsImF1ZGllbmNlIl0sImRhdGVDbGFpbSI6MTU0NTk4NDkwMCwibmJmIjoxNTQ1OTgzMTAwLCJsb25nQ2xhaW0iOjEyMywiYm9vbGVhbkNsYWltIjp0cnVlLCJybHMiOlsiQURNSU5JU1RSQVRPUiIsIlVTRVIiXSwiZXhwIjoxNTQ1OTg0MDAwLCJpYXQiOjE1NDU5ODMxMDAsImp0aSI6ImFmYWQ4MjEyLTI3ZGEtNDZjZC1hOTBiLWNlN2MyNTAyYjk1MyJ9"
    @signature "icN1383zb3hmYUfWgG3GxRu-_0y2rmoL6duQSuhpT7A"

    @invalid "The Token's Signature resulted invalid when verified using the Algorithm: HS256"

    test "expiration date changed" do
        token_string = @header <> "." <> @payload_expire_date_changed <> "." <> @signature

        assert Jwt.parse(ExtendedToken.new(@service_name), token_string) ==
                 {:error, %ForbiddenError{message: @invalid}}
    end

    test "uid changed" do
        token_string = @header <> "." <> @payload_user_id_uid_changed <> "." <> @signature

        assert_raise ForbiddenError, @invalid, fn ->
            Jwt.parse!(ExtendedToken.new(@service_name), token_string)
        end
    end

    test "one changed claim of a token of ours" do
        token_string =
            @service_name |> ExtendedToken.new() |> Data.make_fully_populated_token() |> to_string()

        [header, payload, signature] = String.split(token_string, ".")

        changed =
            payload
            |> Base.url_decode64!(padding: false)
            |> JSON.decode!()
            |> Map.put("rls", ["ADMINISTRATOR", "ROOT"])
            |> JSON.encode!()
            |> Base.url_encode64(padding: false)

        assert {:error, %ForbiddenError{message: @invalid}} =
                 Jwt.parse(
                     ExtendedToken.new(@service_name),
                     Enum.join([header, changed, signature], ".")
                 )
    end
end
