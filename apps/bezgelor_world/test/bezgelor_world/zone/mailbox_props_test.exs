defmodule BezgelorWorld.Zone.MailboxPropsTest do
  @moduledoc """
  Mailboxes that could not be used (#1005): Galeras' Tempest Chronicle House, XAS Forward Camp and
  Skywatch (reports 799, 2096, 2117, 2118). The client's map has a mailbox prop at each
  (PRP_Mailbox_Defiance_000, props 5729888, 5729899, 5729895, 2 to 3 m from where the reporters stood)
  and the NexusForever capture has no unit for it, so the client drew an inert prop: no highlight, no
  interaction. A mailbox is a unit of entity type 12 bound to its prop (`active_prop_id`, the prop's
  id), as the 99 captured ones are. Every mailbox prop of the open worlds that the capture has no
  unit for now has one: five in Galeras, one in Malgrave.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Zone.Creatures

  @mailbox 12

  # {world, prop id, where the prop stands}: from the area files' PROp records of the client's map.
  @props [
    {51, 5_729_888, [5189.92, -886.22, -2340.46]},
    {51, 5_729_899, [5634.53, -1011.41, -2440.67]},
    {51, 5_729_895, [5800.87, -878.73, -2550.12]},
    {51, 5_729_912, [5104.4, -874.9, -2875.6]},
    {51, 981_248, [5786.8, -983.6, -865.6]},
    {1061, 6_725_656, [2312.47, -750.96, 2144.32]}
  ]

  # Where the three reporters of #1005 stood.
  @reports [
    {"799 Tempest Chronicle House", 5_729_888, [5186.8, -886.5, -2341.1]},
    {"2117 XAS Forward Camp", 5_729_899, [5632.5, -1011.8, -2440.8]},
    {"2118 Skywatch", 5_729_895, [5803.2, -879.3, -2549.6]}
  ]

  defp dist([ax, ay, az], [bx, by, bz]),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp mailboxes(world) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
    Enum.filter(defs, &(&1.entity_type == @mailbox))
  end

  test "each reporter stood within 4 m of a mailbox unit bound to the map's prop" do
    boxes = mailboxes(51)

    for {report, prop, at} <- @reports do
      assert box = Enum.find(boxes, &(&1[:active_prop_id] == prop)),
             "no mailbox on prop #{prop} (report #{report})"

      assert dist(box.position, at) < 4.0
    end
  end

  test "every mailbox prop the capture had no unit for has one unit, standing on it" do
    for {world, prop, at} <- @props do
      assert [box] = Enum.filter(mailboxes(world), &(&1[:active_prop_id] == prop)),
             "world #{world}, prop #{prop}"

      assert dist(box.position, at) < 0.1
      assert box.creature_id == 40_836
      # The creature's own faction, as a captured mailbox has (a mailbox is neutral to both).
      assert box[:faction1] == nil
    end
  end
end
