defmodule BezgelorCore.Breath do
  @moduledoc """
  A player's breath under water: a meter of 0 to 100 that runs down while they are submerged,
  fills again at the surface, and hurts them once it is empty.

  What the client fixes: the meter is the player's float stat 19 (`ServerEntityStatUpdateFloat`);
  the client's setter for it (WildStar64.exe 0x140466490, reached from the stat handler's case 19)
  raises the interface event `BreathChanged` for the local player, the Hazards add-on draws the bar
  against a maximum of 100 and hides it at 100; the damage of an empty meter reaches the client as a
  health update with the Suffocate flag (0x200), which raises `Breath_FlashEvent`
  (handler 0x1403da0b0); the decay is the unit property BreathDecay (UnitProperty2 125, default 0.8).
  Spells that change the property (20 effects: the water-breathing buffs) change the rate.

  What is designed (docs/design/designed-values.md, "Breath under water"): the decay is read as
  points a second, the meter fills at `refill_per_second/0` and an empty one costs
  `damage_fraction/0` of the maximum health a second. No client table gives those.

  Pure: `step/4` takes the meter and returns the new one and the damage fraction.
  """

  @max 100.0
  @default_decay 0.8
  @refill_per_second 25.0
  @damage_fraction 0.05

  @doc "The full meter (the client's maximum)."
  @spec max() :: float()
  def max, do: @max

  @doc "BreathDecay's value with no modifier (UnitProperty2 125)."
  @spec default_decay() :: float()
  def default_decay, do: @default_decay

  @doc "Points a second the meter fills at the surface."
  @spec refill_per_second() :: float()
  def refill_per_second, do: @refill_per_second

  @doc "The share of the maximum health an empty meter costs each second."
  @spec damage_fraction() :: float()
  def damage_fraction, do: @damage_fraction

  @doc """
  The meter after `seconds` with the player `submerged?` or not, at `decay` points a second
  (a decay of 0 or less is a player who needs no air), and the share of their maximum health they
  lose: the time the meter was empty, so a meter that runs out half way through the interval is
  charged for the rest of it.
  """
  @spec step(number(), boolean(), number(), number()) :: {float(), float()}
  def step(breath, submerged?, decay, seconds)

  def step(breath, true, decay, seconds) when decay > 0 do
    left = breath - decay * seconds
    # The seconds spent at zero: all of them when it was already empty.
    empty_for = if left < 0, do: Kernel.min(seconds, -left / decay), else: 0.0
    {Kernel.max(left, 0.0), empty_for * @damage_fraction}
  end

  def step(breath, _submerged?, _decay, seconds),
    do: {Kernel.min(breath + @refill_per_second * seconds, @max), 0.0}
end
