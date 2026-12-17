defmodule BezgelorWorld.Durability.Wear do
  @moduledoc """
  Durability lost by use (designed; see `BezgelorWorld.Durability`): a weapon
  loses 1% after every `hits_per_percent/0` hits it lands, and an armor piece
  loses 1% after every `hits_per_percent/0` hits its wearer takes, the
  pieces taking turns.

  Pure bookkeeping: a player's counters (`new/0`) and the verdict of each hit.
  The zone keeps one per player and hands the verdicts to
  `BezgelorWorld.Durability.Service`.
  """

  # Hits per 1% of durability (to tune, `config :bezgelor_world, wear_hits_per_percent`).
  @hits_per_percent 100

  @type t :: %{dealt: non_neg_integer(), taken: non_neg_integer(), cursor: non_neg_integer()}
  @type loss :: nil | :weapon | {:armor, non_neg_integer()}

  @doc "Fresh counters."
  @spec new() :: t()
  def new, do: %{dealt: 0, taken: 0, cursor: 0}

  @doc "Hits per 1% of durability lost to use."
  @spec hits_per_percent() :: pos_integer()
  def hits_per_percent,
    do: Application.get_env(:bezgelor_world, :wear_hits_per_percent, @hits_per_percent)

  @doc """
  Register a hit the player `:dealt` or `:taken`. Returns the new counters and
  what loses a percent, if anything: `:weapon`, or `{:armor, n}` where `n`
  counts the armor losses so far (the caller takes the `n`-th piece, modulo
  the number of armor pieces).
  """
  @spec hit(t(), :dealt | :taken) :: {t(), loss()}
  def hit(wear, :dealt) do
    count = wear.dealt + 1

    if count >= hits_per_percent(),
      do: {%{wear | dealt: 0}, :weapon},
      else: {%{wear | dealt: count}, nil}
  end

  def hit(wear, :taken) do
    count = wear.taken + 1

    if count >= hits_per_percent(),
      do: {%{wear | taken: 0, cursor: wear.cursor + 1}, {:armor, wear.cursor}},
      else: {%{wear | taken: count}, nil}
  end

  @doc "The piece of `armor` (a list) that takes armor loss number `n`; nil without armor."
  @spec pick([map()], non_neg_integer()) :: map() | nil
  def pick([], _n), do: nil
  def pick(armor, n), do: Enum.at(armor, rem(n, length(armor)))
end
