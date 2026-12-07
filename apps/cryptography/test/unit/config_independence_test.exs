defmodule SetmyInfo.Cryptography.ConfigIndependenceTest do
    # Not async: changes argon2_elixir's application environment, which is
    # global to the VM.
    use ExUnit.Case, async: false

    alias SetmyInfo.Cryptography

    @pepper "pepper-0123456789abcdefghijklmno"
    @salt "somesaltSOMESALT"
    @keys [:t_cost, :m_cost, :parallelism, :argon2_type]

    setup do
        saved = for key <- @keys, do: {key, Application.fetch_env(:argon2_elixir, key)}

        on_exit(fn ->
            for {key, value} <- saved do
                case value do
                    {:ok, original} -> Application.put_env(:argon2_elixir, key, original)
                    :error -> Application.delete_env(:argon2_elixir, key)
                end
            end
        end)
    end

    test "config :argon2_elixir does not change derived keys" do
        # argon2_elixir falls back to these settings for every parameter not
        # passed explicitly. If derive_user_kek/4 relied on them, someone's
        # unrelated `config :argon2_elixir, t_cost: 1` would change every
        # USER_KEK and lock all users out of their data.
        Application.put_env(:argon2_elixir, :t_cost, 1)
        Application.put_env(:argon2_elixir, :m_cost, 8)
        Application.put_env(:argon2_elixir, :parallelism, 1)
        Application.put_env(:argon2_elixir, :argon2_type, 1)

        # Same known answer as in cryptography_test.exs.
        assert Cryptography.derive_user_kek("correct horse battery staple", @salt, @pepper)
               |> Base.encode16(case: :lower) ==
                   "dcff54ae35fd2e7f252dee13c722318b1f659726d71eea47354c5420515ccbdc"
    end
end
