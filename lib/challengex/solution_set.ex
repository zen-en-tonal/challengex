defmodule Challengex.SolutionSet do
  @moduledoc """
  A set of uint64 solutions submitted by the client.

  Wire format (big-endian):

      <<count::32, sol_0::64, sol_1::64, ...>>
  """

  defstruct [:solutions]

  @type t :: %__MODULE__{solutions: [non_neg_integer()]}

  @doc "Creates a SolutionSet from a list of uint64 integers."
  @spec new([non_neg_integer()]) :: t()
  def new(solutions) when is_list(solutions), do: %__MODULE__{solutions: solutions}

  @doc "Encodes the solution set to binary."
  @spec encode(t()) :: binary()
  def encode(%__MODULE__{solutions: solutions}) do
    count = length(solutions)
    body = for s <- solutions, into: <<>>, do: <<s::64>>
    <<count::32, body::binary>>
  end

  @doc "Decodes a binary into a SolutionSet."
  @spec decode(binary()) :: {:ok, t()} | {:error, :invalid_solution_set}
  def decode(<<count::32, rest::binary>>) when byte_size(rest) == count * 8 do
    solutions = for <<sol::64 <- rest>>, do: sol
    {:ok, %__MODULE__{solutions: solutions}}
  end

  def decode(_), do: {:error, :invalid_solution_set}
end
