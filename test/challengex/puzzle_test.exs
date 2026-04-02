defmodule Challengex.PuzzleTest do
  use ExUnit.Case, async: true

  alias Challengex.Puzzle

  test "new/3 produces a puzzle with correct fields" do
    puzzle = Puzzle.new(20, 2, 60)
    assert puzzle.version == 1
    assert puzzle.difficulty == 20
    assert puzzle.k == 2
    assert puzzle.expires_at > System.os_time(:second)
    assert is_integer(puzzle.nonce)
  end

  test "encode/1 produces a 25-byte binary" do
    puzzle = Puzzle.new(20, 1, 60)
    assert byte_size(Puzzle.encode(puzzle)) == 25
  end

  test "encode/decode round-trip" do
    puzzle = Puzzle.new(18, 3, 30)
    assert {:ok, decoded} = puzzle |> Puzzle.encode() |> Puzzle.decode()
    assert decoded == puzzle
  end

  test "decode/1 returns error for invalid binary" do
    assert {:error, :invalid_puzzle} = Puzzle.decode("too short")
    assert {:error, :invalid_puzzle} = Puzzle.decode(<<1, 2, 3>>)
  end
end
