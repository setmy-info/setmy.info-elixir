defmodule SetmyInfo.Bpmn.VariablesTest do
    use ExUnit.Case, async: true

    alias SetmyInfo.Bpmn.Variables

    doctest Variables

    test "renders nested values, numbers and absent values" do
        variables = %{"order" => %{"id" => 7, "paid" => true}, "name" => "Ann"}

        assert Variables.render("${name}/${order.id}/${order.paid}/${missing}", variables) ==
                 "Ann/7/true/"
    end

    test "sanitizes atoms and dates for JSON" do
        sanitized = Variables.sanitize(%{"a" => :b, "d" => ~D[2026-12-21]})
        assert sanitized == %{"a" => "b", "d" => "2026-12-21"}
    end

    test "measures the JSON size" do
        assert Variables.within?(%{"a" => "b"}, 100)
        refute Variables.within?(%{"a" => String.duplicate("x", 200)}, 100)
    end
end
