defmodule BezgelorCore.PeriodicDraw do
  @moduledoc """
  Which quests of a rotating group a day offers, drawn as the client draws them.

  The client decides this by itself: a PeriodicQuestGroup (a giver's rotating dailies, a tier of the Contract Board)
  holds more quests than it offers a day, and the client picks them with a Mersenne Twister (MT19937) seeded from the
  group's id and the DailyRandomSeed the server sent (ServerQuestInit). A giver shows only the quests of that pick, so
  a server that wants to know what a player is offered has to draw the same ones.

  Read from the client (the draw 0x14048a578 to 0x14048a9b9, the generator 0x1401ae3c0, 0x1401ae490 and 0x1401ae4e0):
  for each place, counted down from the number on offer to 1, the generator is seeded with group id + place + seed, its
  first number picks one of the quests left by their weights, and that quest is taken out.

  Checked against the game: with the seed 0 the server used to send, this gives the six contracts players were seen to
  ask for (9894, 9935 and 10106 of group 53, 9891 of 54, 9942 and 9946 of 50).
  """

  import Bitwise

  @mask 0xFFFF_FFFF

  @doc """
  The quests group `group_id` offers: `offer` of `quests`, a list of `{quest_id, weight}` in id order (Quest2
  `periodicQuestWeight`), for the day's `seed`. Only quests with a repeat period (Quest2 `questRepeatPeriodEnum`) take
  part; the caller leaves the others out. In the order drawn; all of them when the group offers as many as it has.
  """
  @spec draw(
          non_neg_integer(),
          non_neg_integer(),
          [{non_neg_integer(), pos_integer()}],
          non_neg_integer()
        ) ::
          [non_neg_integer()]
  def draw(group_id, offer, quests, seed),
    do: pick(min(offer, length(quests)), group_id, quests, seed)

  defp pick(0, _group_id, _quests, _seed), do: []

  defp pick(place, group_id, quests, seed) do
    total = quests |> Enum.map(&elem(&1, 1)) |> Enum.sum()
    # The client scales the number to [0, 1) and multiplies; whole numbers give the same result.
    point = if total <= 1, do: 0, else: (first_number(group_id + place + seed) * total) >>> 32
    {id, rest} = take_at(quests, point, [])
    [id | pick(place - 1, group_id, rest, seed)]
  end

  defp take_at([{id, weight} | rest], point, before) when point < weight or rest == [],
    do: {id, Enum.reverse(before, rest)}

  defp take_at([{_, weight} = quest | rest], point, before),
    do: take_at(rest, point - weight, [quest | before])

  @doc "The first number MT19937 gives after it is seeded with `seed` (its low 32 bits)."
  @spec first_number(integer()) :: non_neg_integer()
  def first_number(seed) do
    # The first number needs three words of the generator's state: 0, 1 and 397.
    word0 = seed &&& @mask
    word1 = next_word(word0, 1)
    word397 = Enum.reduce(2..397, word1, &next_word(&2, &1))

    y = (word0 &&& 0x8000_0000) ||| (word1 &&& 0x7FFF_FFFF)
    twist = if (y &&& 1) == 1, do: 0x9908_B0DF, else: 0

    temper(bxor(bxor(word397, y >>> 1), twist))
  end

  defp next_word(word, index), do: 0x6C07_8965 * bxor(word, word >>> 30) + index &&& @mask

  defp temper(y) do
    y = bxor(y, y >>> 11)
    y = bxor(y, y <<< 7 &&& 0x9D2C_5680)
    y = bxor(y, y <<< 15 &&& 0xEFC6_0000)
    bxor(y, y >>> 18)
  end
end
