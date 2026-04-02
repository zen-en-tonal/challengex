defmodule Challengex.Difficulty do
  @moduledoc """
  Behaviour for request-aware PoW difficulty resolution in `Challengex.Plug`.

  Configure the plug with either a static integer difficulty:

      plug Challengex.Plug, secret: "secret", difficulty: 20

  Or a module implementing this behaviour:

      defmodule MyApp.PowDifficulty do
        @behaviour Challengex.Difficulty

        @impl true
        def difficulty(%Plug.Conn{request_path: "/expensive"}), do: 22
        def difficulty(_conn), do: 18
      end

      plug Challengex.Plug, secret: "secret", difficulty: MyApp.PowDifficulty

  The callback must return an integer in `1..256`.
  """

  @callback difficulty(Plug.Conn.t()) :: pos_integer()
end
