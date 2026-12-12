defmodule BezgelorCore.RestCycle do
  @moduledoc """
  A resting creature's day (pure): it lies in its rest pose, gets up, walks a few metres
  around its spawn, stands a moment and lies down again (`BezgelorData.RestCycles` says
  which creatures, and how long each part takes).

  A creature whose `walk_m` is at most 0 lies until it is disturbed, then lies down again.

  The state is `%{phase: phase, at: ms}`, or nil for a creature that was disturbed (a
  fight, a respawn) and stands:

    * `:asleep` - lying until `at` (nil: not drawn yet; the first rest is a random part of
      the longest, so the creatures of a camp do not all get up at once);
    * `:rising` - getting up until `at` (the model's get-up clip), then it walks;
    * `:walking` - walking, until the world says it has stopped;
    * `:awake` - standing until `at`, then it lies down;
    * `:lying_down` - playing the way down until `at` (`down_ms`), then it holds the rest pose.

  `step/5` says what to do now: `:none`, `:rise` (the way up), `{:walk, metres}` (a walk to a
  point that far from its spawn), `:lie_down` (the way down) or `:hold` (the rest pose, held,
  `down_ms` after the way down began; with `down_ms` 0 the pose is held at once). Designed
  (docs/design/designed-values.md, "Resting creatures"). `rand` returns a float in [0, 1).
  """

  @type phase :: :asleep | :rising | :walking | :awake | :lying_down
  @type t :: %{phase: phase(), at: integer() | nil} | nil
  @type entry :: %{
          required(:rest_ms) => {pos_integer(), pos_integer()},
          required(:rise_ms) => non_neg_integer(),
          required(:walk_m) => {number(), number()},
          required(:settle_ms) => non_neg_integer(),
          optional(:down_ms) => non_neg_integer(),
          optional(atom()) => term()
        }
  @type action :: :none | :rise | {:walk, float()} | :lie_down | :hold

  @doc "The state a resting creature is spawned in: lying, its first rest not drawn yet."
  @spec spawned() :: t()
  def spawned, do: %{phase: :asleep, at: nil}

  @doc """
  What a creature in `rest` does at `now`, and its next state. `moving?` says whether it is
  still walking (its walk is the world's to run).
  """
  @spec step(t(), entry(), integer(), boolean(), (() -> float())) :: {action(), t()}
  def step(rest, entry, now, moving?, rand \\ &:rand.uniform/0)

  # Disturbed: it stands a moment where it is, then lies down.
  def step(nil, entry, now, _moving?, _rand), do: {:none, %{phase: :awake, at: now + entry.settle_ms}}

  # On its way down: then it holds the pose and rests.
  def step(%{phase: :lying_down, at: at}, entry, now, _moving?, rand) when now >= at,
    do: {:hold, asleep(entry, now, rand)}

  # One that does not walk (`walk_m` up to 0: the Whimthorns, hidden as plants) lies until it is disturbed.
  def step(%{phase: :asleep} = rest, %{walk_m: {_min, max}}, _now, _moving?, _rand) when max <= 0,
    do: {:none, rest}

  def step(%{phase: :asleep, at: nil}, %{rest_ms: {_min, max}}, now, _moving?, rand),
    do: {:none, %{phase: :asleep, at: now + 1 + trunc(rand.() * max)}}

  def step(%{phase: :asleep, at: at}, entry, now, _moving?, _rand) when now >= at,
    do: {:rise, %{phase: :rising, at: now + entry.rise_ms}}

  def step(%{phase: :rising, at: at}, %{walk_m: {min, max}}, now, _moving?, rand) when now >= at,
    do: {{:walk, min + rand.() * (max - min)}, %{phase: :walking, at: nil}}

  def step(%{phase: :walking}, entry, now, false, _rand), do: {:none, %{phase: :awake, at: now + entry.settle_ms}}

  def step(%{phase: :awake, at: at}, entry, now, _moving?, _rand) when now >= at,
    do: {:lie_down, %{phase: :lying_down, at: now + Map.get(entry, :down_ms, 0)}}

  def step(rest, _entry, _now, _moving?, _rand), do: {:none, rest}

  @doc "Whether a creature in `rest` lies in its rest pose or is on its way down."
  @spec lying?(t()) :: boolean()
  def lying?(%{phase: phase}) when phase in [:asleep, :lying_down], do: true
  def lying?(_rest), do: false

  defp asleep(%{rest_ms: {min, max}}, now, rand), do: %{phase: :asleep, at: now + min + trunc(rand.() * (max - min))}
end
