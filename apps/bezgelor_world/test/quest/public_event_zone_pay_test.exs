defmodule BezgelorWorld.Quest.PublicEventZonePayTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}, count}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned, count: count}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.Quest.PublicEventZonePayTest do
  @moduledoc """
  A public event other than the SuperMall's, finished in a real zone instance by a character of the database,
  and what it pays: the ordinary reward of `PublicEvent.Rewards.for_event/2` (experience and credits) through
  the zone's reward path, `finish_out`, `apply_item` and the quest store. The event is 154 (the Ultrabot,
  proximity, one unit); its wallet, bags, OmniBit balance and ledger are read from the database.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorDb.DataCase, only: [account_with_character: 0]

  alias BezgelorDb.{AccountCurrencies, Inventory}
  alias BezgelorWorld.Loot.Seed
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.PublicEventZonePayTest.Spawner

  @ultrabot 12_526
  @credits 1
  @event 154
  # The loot seed fixes the event's gear draw (key {:event_reward, 154, class}), so the reward is the same in every run.
  @seed 1
  @class 1

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(BezgelorDb.Repo)
    Ecto.Adapters.SQL.Sandbox.mode(BezgelorDb.Repo, {:shared, self()})

    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, BezgelorWorld.Quest.DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    Seed.put!(@seed)
    on_exit(fn -> Seed.clear() end)

    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  defp ultrabot_def do
    %{
      "id" => 154,
      "start" => %{"kind" => "proximity"},
      "anchor" => [0.0, 0.0, 0.0],
      "radius" => 40,
      "units" => [%{"objective" => 371, "creature_ids" => [@ultrabot]}],
      "cooldown_ms" => 600_000
    }
  end

  defp zone do
    events = Definitions.parse(%{"events" => [ultrabot_def()]}) |> Map.values()

    start_zone(
      public_events: events,
      scripts: [{:map, :all, Spawner, nil}]
    )
  end

  defp spawn_units(zone, creature_id, position) do
    before = creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)
    :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, position, 1}])
    (creatures_of(zone, creature_id, position, 60.0) |> Enum.map(& &1.entity.guid)) -- before
  end

  test "a public event other than the SuperMall's pays its designed credits to the wallet, with no item, OmniBit or ledger row",
       %{account: account, character: character} do
    id = character.id
    zone = zone()
    [bot] = spawn_units(zone, @ultrabot, {5.0, 0.0, 5.0})

    player =
      enter(zone, connection(),
        id: id,
        position: {3.0, 0.0, 3.0},
        character: [level: 20, class: @class, account_id: account.id]
      )

    await_packet(:server_public_event_start, 3_000)
    damage(zone, bot, player, 10_000_000)
    await_packet(:server_public_event_end)
    await_packet(:server_experience_gained)

    # The member's reward, read from the wallet, the bags, the OmniBit balance and the ledger. The member
    # reached medal tier 0 (no medal): the reward of Rewards.for_event(0, 20), 810 credits (difficulty 2 at
    # level 20: 20 ^ 1.93 x 2.5), and no gear (tier 0 has none).
    list = activity(zone, :public_events)
    finished = Enum.find(list.finished, &(&1.id == @event))
    assert finished, "the event did not finish: #{inspect(list.finished)}"

    assert Map.fetch!(finished.medals, id) == 0
    assert Map.get(Inventory.money(id), @credits, 0) == 810
    assert Inventory.get_items(id, :bag) == []
    assert AccountCurrencies.balance(account.id, 6) == 0
    assert AccountCurrencies.transactions(account.id) == []
    assert script_errors(zone) == []
  end
end
