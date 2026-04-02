defmodule Challengex.SolutionSetTest do
  use ExUnit.Case, async: true

  alias Challengex.SolutionSet

  test "encode/decode round-trip" do
    ss = SolutionSet.new([1, 2, 3])
    assert {:ok, decoded} = ss |> SolutionSet.encode() |> SolutionSet.decode()
    assert decoded.solutions == [1, 2, 3]
  end

  test "encode/decode empty solution set" do
    ss = SolutionSet.new([])
    assert {:ok, decoded} = ss |> SolutionSet.encode() |> SolutionSet.decode()
    assert decoded.solutions == []
  end

  test "decode/1 returns error for invalid binary" do
    assert {:error, :invalid_solution_set} = SolutionSet.decode("bad")
    # count says 2 solutions but only 1 present
    assert {:error, :invalid_solution_set} = SolutionSet.decode(<<2::32, 0::64>>)
  end
end
