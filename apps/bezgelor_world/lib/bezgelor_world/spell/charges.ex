defmodule BezgelorWorld.Spell.Charges do
  @moduledoc """
  Ability charges (Spell4 abilityChargeCount / abilityRechargeTime /
  abilityRechargeCount), ported from NexusForever `CharacterSpell`: an ability
  with charges starts full; each cast uses one (`Spell.CheckCast` fails with
  SpellNoCharges at 0); while below the maximum, every abilityRechargeTime it
  regains abilityRechargeCount. Each change is sent as
  ServerSpellAbilityCharges (Spell4Base id, count). Concentrated Blade (Esper,
  level 4) and Punish (Stalker, level 5) have two.

  State is `%{spell4_id => %{count, recharging, due}}` (absent: full), `due` the
  time the running recharge ends; the caster schedules `{:schedule_recharge, ms,
  spell4_id}` and calls `recharge/3`.

  A ModifySpellCooldown that matches the ability changes its running recharge as
  it changes a cooldown (`modify/6`). The client does the same to its recharge bar:
  the action bar's copy of the effect (WildStar64.exe 1.7.8.16042, 0x1405a7380)
  walks the ability charges (the map at +0x6da0 that ServerSpellAbilityCharges
  fills, 0x1405a6c90), and for each one below its maximum with its timer running
  and matched by the selector, reads the timer's remaining time, applies the mode
  and restarts the timer with the result. Impale's "Punish - Fluff" (70775) takes
  1.5 s off Punish's recharge this way. A timer that a change superseded is
  ignored when it fires before the recharge's `due` time.
  """

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerSpellAbilityCharges
  alias BezgelorWorld.Spell.CooldownModifier

  @doc "The ability's maximum charges (0: it has none)."
  @spec max(map()) :: non_neg_integer()
  def max(spell4), do: Map.get(spell4, :ability_charge_count, 0) || 0

  @doc "Charges left (the maximum when unused)."
  @spec count(map(), map()) :: non_neg_integer()
  def count(charges, spell4) do
    case Map.get(charges, spell4.id) do
      %{count: count} -> count
      nil -> max(spell4)
    end
  end

  @doc "Can the ability be cast (no charges, or one left)?"
  @spec available?(map(), map()) :: boolean()
  def available?(charges, spell4), do: max(spell4) == 0 or count(charges, spell4) > 0

  @doc "Use a charge: the new state and the actions (the charge packet, and the recharge timer if it wasn't running)."
  @spec use(map(), map(), integer()) :: {map(), list()}
  def use(charges, spell4, now) do
    if max(spell4) == 0 do
      {charges, []}
    else
      entry = Map.get(charges, spell4.id, %{count: max(spell4), recharging: false})
      count = Kernel.max(entry.count - 1, 0)

      {due, timer} =
        if entry.recharging,
          do: {Map.get(entry, :due), []},
          else: start_timer(spell4, now)

      {Map.put(charges, spell4.id, %{count: count, recharging: true, due: due}),
       [packet(spell4, count) | timer]}
    end
  end

  @doc """
  A recharge timer fired: regain charges, and keep the timer going while below the maximum.
  A timer that fires before the running recharge is due (one a ModifySpellCooldown superseded),
  or when no recharge is running, does nothing.
  """
  @spec recharge(map(), map(), integer()) :: {map(), list()}
  def recharge(charges, spell4, now) do
    case Map.get(charges, spell4.id) do
      %{count: count, recharging: true} = entry ->
        if superseded?(entry, now) do
          {charges, []}
        else
          count =
            min(
              count + Kernel.max(Map.get(spell4, :ability_recharge_count, 1) || 1, 1),
              max(spell4)
            )

          full? = count >= max(spell4)

          {due, timer} =
            if full?,
              do: {nil, []},
              else: start_timer(spell4, now)

          {Map.put(charges, spell4.id, %{count: count, recharging: not full?, due: due}),
           [packet(spell4, count) | timer]}
        end

      _ ->
        {charges, []}
    end
  end

  # A recharge timer starting now: its due time and the action that schedules it.
  defp start_timer(spell4, now) do
    ms = recharge_time(spell4)
    {now + ms, [{:schedule_recharge, ms, spell4.id}]}
  end

  defp superseded?(entry, now) do
    case Map.get(entry, :due) do
      due when is_integer(due) -> now < due
      _ -> false
    end
  end

  @doc """
  ModifySpellCooldown (`Spell.CooldownModifier`) on the running recharges: each one the selector
  (`selector`, `id`) matches gets the mode's new remaining time, and a timer for it. Returns the
  new state and the `{:schedule_recharge, ...}` actions. No packet: the client applies the effect
  to its own recharge bar when ServerSpellGo lists it.
  """
  @spec modify(map(), integer(), integer(), integer(), float(), integer()) :: {map(), list()}
  def modify(charges, selector, id, mode, value, now) do
    changes =
      for {spell4_id, %{recharging: true, due: due}} <- Enum.sort(charges),
          is_integer(due),
          due > now,
          CooldownModifier.matches?(selector, id, spell4_id),
          remaining = CooldownModifier.remaining(mode, due - now, value),
          remaining != due - now,
          do: {spell4_id, remaining}

    Enum.reduce(changes, {charges, []}, fn {spell4_id, remaining}, {charges, actions} ->
      {Map.update!(charges, spell4_id, &%{&1 | due: now + remaining}),
       actions ++ [{:schedule_recharge, remaining, spell4_id}]}
    end)
  end

  @doc """
  ModifyAbilityCharges: add `delta` charges (up to the maximum; the recharge
  timer keeps running while still below it).
  """
  @spec add(map(), map(), integer()) :: {map(), list()}
  def add(charges, spell4, delta) do
    case Map.get(charges, spell4.id) do
      %{count: count} = entry when delta != 0 ->
        count = count |> Kernel.+(delta) |> Kernel.max(0) |> min(max(spell4))
        full? = count >= max(spell4)
        recharging = entry.recharging and not full?

        due = if recharging, do: Map.get(entry, :due)
        entry = Map.merge(entry, %{count: count, recharging: recharging, due: due})

        {Map.put(charges, spell4.id, entry), [packet(spell4, count)]}

      _ ->
        {charges, []}
    end
  end

  defp recharge_time(spell4), do: Kernel.max(Map.get(spell4, :ability_recharge_time, 0) || 0, 1000)

  @doc "ServerSpellAbilityCharges for a spell and count, as a caster action."
  @spec packet(map(), non_neg_integer()) :: tuple()
  def packet(spell4, count) do
    {:ok, writer} =
      ServerSpellAbilityCharges.write(
        %ServerSpellAbilityCharges{spell_id: spell4.base_spell_id, ability_charge_count: count},
        PacketWriter.new()
      )

    {:to_caster, :server_spell_ability_charges, PacketWriter.to_binary(writer)}
  end
end
