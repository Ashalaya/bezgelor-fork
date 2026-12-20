defmodule BezgelorWorld.Quest.UnservedDailies do
  @moduledoc """
  The rotating daily quests the server cannot see through to the end, so a new one is not handed out
  (`Quest.QuestLog.accept/3` answers `:daily_not_served`).

  A rotating daily is one of a PeriodicQuestGroup that offers fewer quests than it holds; the client draws which
  ones are on offer from the day's number (`Quest.QuestLog.daily_seed/1`, `BezgelorCore.PeriodicDraw`). While that
  number never changed, most of them never came up. Now each of them has its day, and these would sit in the quest
  log without ever moving, or could never be handed in. A quest already in the log is left alone.

  Each was checked against the client tables, the spawns and the rules that count steps
  (`Quest.ObjectiveRules`, `Zone.PublicEvents`). Take one out when what it lacks is there.
  """

  # A step that asks for something the server does not count: the client row names no unit, group or place
  # (ActivateEntity with `data` 0), so only its text says what it wants.
  @uncounted [
    # "Participating in the battleground" Daggerstone Pass, Halls of the Bloodsworn, Walatiki Temple; a warplot battle.
    9855,
    9856,
    9857,
    9858,
    9859,
    9860,
    9861,
    9862,
    # "Complete the ... adventure" on veteran difficulty: War of the Wilds, Siege of Tempest Refuge, Crimelords of
    # Whitevale, The Malgrave Trail, Bay of Betrayal.
    9865,
    9866,
    9867,
    9868,
    9869,
    9870,
    9871,
    9872,
    10_011,
    10_012,
    # Prime Sanctuary of the Swordmaiden: "Help ... cleanse the Sanctuary" before its last boss.
    9849,
    9850,
    # Prime Outpost M-13 and Prime Rage Logic: not among `ObjectiveRules.prime_event_success_objectives/0`.
    9915,
    9916,
    9919,
    9920,
    # "Graylight's Golden Rule": an objective of type 31, whose meaning is not known.
    6252
  ]

  # A step whose units stand nowhere.
  @no_units [
    # Shade's Eve: A Spirited Eve (both sides), Scare 'Em Silly (Dominion).
    9565,
    9578,
    9593,
    # Prime Coldblood Citadel.
    10_602,
    10_603,
    # Arcterra.
    10_046,
    10_047,
    10_048,
    10_049,
    10_050,
    10_051,
    10_052,
    10_053,
    10_055,
    10_056,
    10_057,
    10_058,
    10_063,
    10_064,
    10_079,
    10_080,
    10_092,
    10_093,
    10_452,
    10_453,
    10_454,
    10_456,
    # The Halon Ring.
    6259,
    6276,
    6409,
    6477,
    6488,
    6515,
    6530,
    9648,
    9649,
    9650,
    9651,
    9652,
    9653,
    9656,
    9657,
    9658,
    9659,
    9664,
    9677,
    9678,
    9679,
    9680,
    9681,
    9682
  ]

  # Nobody stands to hand it in to, and it has no hand-in by communicator (Quest2 flags 0x8, 0x10000).
  @no_receiver [
    # The Halon Ring: Halon Hustle: Accelerite Rush, Out of Orbit.
    6247,
    6505,
    # Shade's Eve, Dominion: Bonfire Night, Shady Characters, The Angel's Pilgrimage.
    9589,
    9591,
    9689
  ]

  @unserved MapSet.new(@uncounted ++ @no_units ++ @no_receiver)

  @doc "Whether `quest_id` is a rotating daily that cannot be finished here."
  @spec unserved?(non_neg_integer()) :: boolean()
  def unserved?(quest_id), do: MapSet.member?(@unserved, quest_id)

  @doc "The quests, by what they lack."
  @spec by_reason() :: %{
          uncounted: [non_neg_integer()],
          no_units: [non_neg_integer()],
          no_receiver: [non_neg_integer()]
        }
  def by_reason, do: %{uncounted: @uncounted, no_units: @no_units, no_receiver: @no_receiver}
end
