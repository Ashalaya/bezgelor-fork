defmodule BezgelorWorld.Guild.CrossFactionOffTest do
  @moduledoc """
  `config :bezgelor_world, guild_cross_faction: false` (CROSS_FACTION_GUILDS=false): a guild
  keeps to one faction again, as retail's did; circles still cross. Not async: it changes the
  application environment the async guild tests read.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.GuildFixtures

  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorWorld.Guild.{Core, Types}

  setup do
    previous = Application.fetch_env(:bezgelor_world, :guild_cross_faction)
    Application.put_env(:bezgelor_world, :guild_cross_faction, false)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:bezgelor_world, :guild_cross_faction, value)
        :error -> Application.delete_env(:bezgelor_world, :guild_cross_faction)
      end
    end)
  end

  defp chars_with_exile,
    do:
      Map.put(chars(), 6, %{
        name: "Char6",
        sex: 0,
        class: 1,
        path: 0,
        level: 20,
        faction: 167,
        last_online: nil
      })

  defp exile, do: %{character_id: 6, name: "Char6", faction: 167}

  test "a guild refuses the other faction" do
    refute Types.cross_faction_guilds?()
    assert Types.faction_locked?(1)

    {s, e} = Core.invite(state(chars: chars_with_exile()), 2, 7, exile(), false, now())
    assert :privilege_restricted in results(sent(e, 2))
    assert s.invites == %{}
  end

  test "a circle still crosses factions" do
    refute Types.faction_locked?(2)

    s =
      Core.new()
      |> Core.put_chars(chars_with_exile())
      |> Core.add_guild(guild(7, type: 2, name: "Social", members: %{1 => 0}))

    {_s, e} = Core.invite(s, 1, 7, exile(), false, now())
    assert Enum.any?(sent(e, 6), &match?(%P.Invite{type: 2}, &1))
  end
end
