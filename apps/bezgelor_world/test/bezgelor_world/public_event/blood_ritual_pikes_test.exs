defmodule BezgelorWorld.BloodRitualPikesTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: 1}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.BloodRitualPikesTest do
  @moduledoc """
  Bloodfire Blood Ritual (PublicEvent 96, Deradune, Bloodfire Village; issue 1052): its one
  objective, "Place Skulls on Pikes" (PublicEventObjective 232, ActivateTargetGroup 2328, count
  40), counts activations of the Bloodfeast Head Pikes (Creature2 9993 and 10041, activate spell
  1817). The server side of the objective: a use of a pike advances the event.

  The client offers a pike only while its Creature2 `prerequisiteIdAnimState` (2281) holds: the
  player carries an Animal Skull (item 6167) or a Humanoid Skull (6200), or holds The Bloodfeast
  (quest 3320) Accepted. What drops the skulls is an open design question (issue 1052), not
  tested here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.PublicEvent.Definitions

  @pike 9_993
  @objective 232

  defp zone(events),
    do:
      start_zone(
        public_events: events,
        scripts: [{:map, :all, BezgelorWorld.BloodRitualPikesTest.Spawner, nil}]
      )

  defp spawn_pike(zone, position) do
    before = creatures_of(zone, @pike, position, 5.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {@pike, position}])

    [guid] =
      eventually(
        fn ->
          (creatures_of(zone, @pike, position, 5.0) |> Enum.map(& &1.entity.guid)) -- before
        end,
        2_000
      )

    guid
  end

  test "placing skulls on the pikes advances Place Skulls on Pikes" do
    d = Definitions.get(96)
    assert d, "event 96 has a definition"
    zone = zone([d])
    {ax, ay, az} = d.anchor

    pikes = for i <- 0..2, do: spawn_pike(zone, {ax + i * 2.0, ay, az + 1.0})
    player = enter(zone, connection(), position: {ax + 2.0, ay, az}, health: 100_000_000)

    await_packet(:server_public_event_start, 4_000)
    assert %{96 => %{status: :active, objectives: %{@objective => 0}}} = public_events(zone)

    for pike <- pikes do
      Instance.activate_unit(zone, player, pike, :cast)
      Process.sleep(1_200)
    end

    assert eventually(
             fn -> match?(%{96 => %{objectives: %{@objective => 3}}}, public_events(zone)) end,
             3_000
           ),
           "three pikes used, three skulls placed: #{inspect(public_events(zone)[96][:objectives])}"
  end
end
