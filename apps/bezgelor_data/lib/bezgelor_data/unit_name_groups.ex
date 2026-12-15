defmodule BezgelorData.UnitNameGroups do
  @moduledoc """
  The creatures a TargetGroup of type 9 lists.

  The client matches a type 9 group against `unit+0x140`, not against the unit's Creature2 id
  (the check at 0x1403b4960, vtable slot 3 of the quest target checker 0x140b66440; type 1 groups
  use slot 2, `0x1403b4940`, which reads the Creature2 row). The unit's field `+0x140` is set from
  the entity-create packet and from nothing else (0x140456960: `+0x140` is the 18-bit value of the
  packet's third unknown structure when that structure is of type 1, else 0). So for a creature
  named in such a group the client finds no match unless the server sends that structure
  (`BezgelorProtocol.Packets.World.ServerEntityCreate`, `unit_name_id`). A TalkToTargetGroup
  objective of a type 9 group ("Rescue Trapped Aurin", 11515: group 3665 = Frazzle 30923) then
  never offers its talk.

  Which value retail sent is not recorded in any table or capture we have. The value is read as the
  creature's own id: 790 of the 1,223 members of the type 9 groups are Creature2 ids (the rest name
  deleted creatures) and the 51 objectives that use them name those creatures. A designed reading
  (docs/design/designed-values.md, Quests).

  The reading does not hold for every group: 790 members being Creature2 ids is about what chance
  gives (69 % of the ids below the largest member, 68,917, are Creature2 rows), and some groups list
  creatures that have nothing to do with their objective. Where an archived page records the units
  the client marked for such an objective, those units count for the group: besides its members
  (`@recorded_units`), or in their place where the objective's own text names them too
  (`@stated_units`). `units/1` gives the creatures a group stands for.
  """

  alias BezgelorData.Store

  @type_9 9

  # Type 9 group => the creatures an archived page records the client marking for the objective that
  # uses it (reference; docs/design/designed-values.md, Quests).
  #
  # 7090, "Xenophobia" (8040 objective 14538, 7896 objective 14171): its members are a Dominion
  # Scientist of the Illium instances 50243, a Turbine Engine 50302 and the Grimvault troopers of quest
  # 8945 (50303-50305). The Jabbithole page xenophobia-8040 (snapshot 2016-04-11T16:12:33Z) lists five
  # "NPCs involved", each with the target frame's active-quest icon: Ridgepaw Sniffer 56489, Spineridge
  # Agent 38079, Spineridge Operative 38083, Ridgepaw Hunter 56490 and Spineridge Watcher 38082, the
  # "Spineridge Agents and their minions" of the text, all spawned in the Corrupted Installation.
  @recorded_units %{
    7090 => [56_489, 38_079, 38_083, 56_490, 38_082]
  }

  # Type 9 group => the creatures that take the place of its members, because the objective's text and
  # its archived Jabbithole page both name them and the members are units of something else. Only for
  # type 9, where reading the members as creature ids is our own choice: a type 1 group that disagrees
  # with a text is kept. Each group is used by the one objective named here.
  @stated_units %{
    # "Toxin Feeders" (5347 objective 7898) and "Neurotoxin Samples" (5348 objective 7911): Toxic Fraz
    # and Toxic Frizlet, at the markers, not Blackfrost Security 22680 and Blackfrost Analyst 22681,
    # units of other quests some 700 m away.
    2351 => [23_301, 23_302],
    6209 => [23_301, 23_302],
    # "Yeti Extermination" (4536 objective 6176): Icemaw Alpha, Mauler and Frostclaw, not the three
    # "Cave Entrance" discovery units 16040-16042.
    1584 => [16_630, 16_631, 16_632],
    # "Securing the Area" (3797 objective 4918) kills through group 1177, a group of groups. Its type 1
    # groups 1891 and 6406 list the Rootbrutes and yetis of the text and the page. The type 9 groups
    # beside them add only units of other content (a Captive Exile Soldier 12537 the player frees for
    # another quest, a hoverbike, a transmitter, deleted creatures), so they stand for nothing.
    959 => [],
    1113 => [],
    1159 => []
  }

  @doc """
  The creatures TargetGroup `group` (a row of type 9) stands for: its stated units where it has some
  recorded, else its members and the units recorded besides them.
  """
  @spec units(map()) :: [non_neg_integer()]
  def units(%{id: id} = group) do
    case @stated_units do
      %{^id => units} -> units
      _ -> listed(group) ++ Map.get(@recorded_units, id, [])
    end
  end

  # The members the row itself lists.
  defp listed(group),
    do: for(i <- 0..6, id = Map.get(group, :"data#{i}", 0), is_integer(id) and id > 0, do: id)

  @doc """
  Whether `creature_id` is listed in a TargetGroup of type 9. The members of a group whose units are
  stated instead (`units/1`) do not count: the client must not mark them for its objective.
  """
  @spec member?(non_neg_integer()) :: boolean()
  def member?(creature_id) when is_integer(creature_id), do: MapSet.member?(members(), creature_id)
  def member?(_creature_id), do: false

  @doc "The creature ids the type 9 groups list, less those of the groups whose units are stated instead."
  @spec members() :: MapSet.t()
  def members do
    case :persistent_term.get({__MODULE__, :members}, nil) do
      nil ->
        groups = Store.list(:target_groups)

        ids =
          for %{type: @type_9} = group <- groups,
              not is_map_key(@stated_units, group.id),
              id <- listed(group),
              into: MapSet.new(),
              do: id

        # Static data not loaded yet (a test without the Store): don't cache.
        if groups != [], do: :persistent_term.put({__MODULE__, :members}, ids)
        ids

      ids ->
        ids
    end
  end

  @doc "Drop the cache (after reloading static data)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :members})
    :ok
  end
end
