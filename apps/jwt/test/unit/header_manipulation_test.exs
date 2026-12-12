defmodule SetmyInfo.Jwt.HeaderManipulationTest do
    @moduledoc "java-jwt-models' HeaderManipulationTest: a token cannot choose its own algorithm."
    use ExUnit.Case, async: true
    use SetmyInfo.Jwt.Data

    alias SetmyInfo.Jwt
    alias SetmyInfo.Jwt.ExtendedToken
    alias SetmyInfo.Jwt.ForbiddenError

    # {}
    @empty_header "e30="
    # {"alg":"none"}
    @alg_none_header "eyJhbGciOiJub25lIn0="
    # {"alg":"xyzabc"}
    @alg_unknown_header "eyJhbGciOiJ4eXphYmMifQ=="
    # {"alg":"HS512","typ":"JWT"} - a real algorithm, but not the service's
    @alg_other_header "eyJhbGciOiJIUzUxMiIsInR5cCI6IkpXVCJ9"
    # {"iss":"Hear And See Systems LLC"}
    @payload "eyJpc3MiOiJIZWFyIEFuZCBTZWUgU3lzdGVtcyBMTEMifQ"
    @signature "5r0jwCR68Rer_Q-OOKcWmqTD0H4OzCXGV9vf5J4i-0g"

    @mismatch "The provided Algorithm doesn't match the one defined in the JWT's Header."

    defp parse(token_string), do: Jwt.parse(ExtendedToken.new(@service_name), token_string)

    test "header removed 1" do
        assert parse("." <> @payload <> "." <> @signature) ==
                 {:error, %ForbiddenError{message: "The string '' doesn't have a valid JSON format."}}
    end

    test "header removed 2" do
        assert parse(@payload <> "." <> @signature) ==
                 {:error,
                  %ForbiddenError{message: "The token was expected to have 3 parts, but got 2."}}
    end

    test "header set empty object" do
        assert parse(@empty_header <> "." <> @payload <> "." <> @signature) ==
                 {:error, %ForbiddenError{message: @mismatch}}
    end

    test "header modified to none algorithm, and with no signature at all" do
        assert parse(@alg_none_header <> "." <> @payload <> "." <> @signature) ==
                 {:error, %ForbiddenError{message: @mismatch}}

        assert parse(@alg_none_header <> "." <> @payload <> ".") ==
                 {:error, %ForbiddenError{message: @mismatch}}
    end

    test "header modified to unknown algorithm" do
        assert parse(@alg_unknown_header <> "." <> @payload <> "." <> @signature) ==
                 {:error, %ForbiddenError{message: @mismatch}}
    end

    test "header modified to another real algorithm" do
        assert parse(@alg_other_header <> "." <> @payload <> "." <> @signature) ==
                 {:error, %ForbiddenError{message: @mismatch}}
    end

    test "payload that is not a JSON object" do
        assert {:error,
                %ForbiddenError{message: "The string '[1]' doesn't have a valid JSON format."}} =
                 parse("eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.WzFd." <> @signature)
    end
end
