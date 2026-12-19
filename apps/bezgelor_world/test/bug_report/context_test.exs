defmodule BezgelorWorld.BugReport.ContextTest do
  @moduledoc """
  What a report captures automatically: the character, world and position, the chosen quest with
  its objectives, the target, the recent casts, the client build, game events and server log
  lines from the minute before, and nothing private (docs/design/bug-reports.md).
  """
  use BezgelorDb.DataCase, async: false

  import BezgelorWorld.BugReportFixtures

  alias Bezgelor.Events.Sink.Postgres
  alias Bezgelor.Events.{Event, Taxonomy}
  alias BezgelorCore.Entity
  alias BezgelorWorld.BugReport.{Activity, Context, LogBuffer}

  require Logger

  setup do
    {account, character} = account_with_character()
    # The test config logs warnings and up; the buffer keeps info lines of a character.
    previous = Logger.level()
    Logger.configure(level: :info)

    on_exit(fn ->
      Logger.configure(level: previous)
      Activity.forget(character.id)
    end)

    {:ok, account: account, character: character, session: session(account, character)}
  end

  defp lookup(entities), do: fn guid -> Map.fetch(entities, guid) end

  defp player_entity(character, target_guid \\ nil) do
    %Entity{
      guid: 1000,
      type: :player,
      name: character.name,
      level: 7,
      zone_id: 647,
      world_id: 426,
      position: {10.04, 20.0, 30.0},
      target_guid: target_guid
    }
  end

  test "character, world, position and the client build", %{
    session: session,
    character: character
  } do
    ctx =
      Context.capture(Map.put(session, :entity_guid, 1000),
        entity_lookup: lookup(%{1000 => player_entity(character)})
      )

    assert ctx["schema"] == 1
    assert ctx["character"]["id"] == character.id
    assert ctx["character"]["name"] == character.name
    assert ctx["character"]["level"] == 7
    assert ctx["character"]["class"] == character.class
    assert ctx["world"]["world_id"] == 426
    assert ctx["world"]["zone_id"] == 647
    assert ctx["position"] == [10.0, 20.0, 30.0]
    assert ctx["server"]["client_build"] == 16_042
    assert is_binary(ctx["captured_at"])
  end

  # Reports 45 and 46 (world 1387): "zone_id": 0, "world_name": null. The player had come into Levian Bay by a
  # teleport that named no zone, so its unit kept zone 0, which won over the zone the client had reported since; and
  # the world's name was read from the WorldZone with the world's id (none for 1387; for 870 a zone in Murkmire).
  test "the zone the client reported wins over a unit's unknown 0; the world is named by its map",
       %{session: session, character: character} do
    entity = %{player_entity(character) | world_id: 1387, zone_id: 0}
    session = Map.merge(session, %{entity_guid: 1000, world_id: 1387, zone_id: 2599})
    ctx = Context.capture(session, entity_lookup: lookup(%{1000 => entity}))

    assert ctx["world"]["world_id"] == 1387
    assert ctx["world"]["zone_id"] == 2599
    assert ctx["world"]["zone_name"] == "The Elder Vault"
    assert ctx["world"]["world_name"] == "Levian Bay"

    # Neither knows the zone: 0, and the world is still named (Levian Bay is world 1387's only map).
    ctx = Context.capture(%{session | zone_id: 0}, entity_lookup: lookup(%{1000 => entity}))
    assert ctx["world"]["zone_id"] == 0
    assert ctx["world"]["zone_name"] == nil
    assert ctx["world"]["world_name"] == "Levian Bay"
  end

  # The levelling worlds of the first release and a zone of each: the old lookup named none of them right (nil for
  # 3460, 1387, 990, 22; "Mobile Containment Facility 1" for 870, "The Magnos" for 426, "Fortune's Loss" for 51,
  # "Darkspire Wilds" for 1634: WorldZones that share the world's id).
  test "every levelling world is named by the map its zone lies in" do
    for {world, zone, name} <- [
          {3460, 0, "The Nexus Virtuality"},
          {1634, 0, "Cryo Awakening Protocol"},
          {870, 1217, "Crimson Isle"},
          {870, 0, "Crimson Isle"},
          {426, 647, "Northern Wilds"},
          {1387, 2599, "Levian Bay"},
          {1387, 1311, "Levian Bay"},
          {990, 1414, "Everstar Grove"},
          {22, 483, "Deradune"},
          {22, 37, "Ellevar"},
          {51, 13, "Algoroc"},
          {51, 248, "Celestion"}
        ] do
      assert Context.world_name(world, zone) == name, "world #{world} zone #{zone}"
    end

    # A world of several maps whose zone is unknown: its asset name, not one of the maps.
    assert Context.world_name(22, 0) == "Western"
  end

  test "the chosen quest: state and every objective with its progress", %{
    session: session,
    character: character
  } do
    {quest_id, title, info} = accept_quest(character.id, 3)

    ctx = Context.capture(session, quest_id: quest_id, entity_lookup: lookup(%{}))
    quest = ctx["quest"]
    assert quest["id"] == quest_id
    assert quest["title"] == title
    assert quest["state"] == "accepted"
    assert length(quest["objectives"]) == length(info.objectives)
    first = hd(quest["objectives"])
    assert first["progress"] == 3
    assert first["id"] == hd(info.objectives).id
  end

  # A completed quest is loaded from quest history with no objective progress (Quest.DbStore), so a
  # report listed each of its objectives at 0, as if the quest had been completed without them.
  test "a completed quest is reported completed, without objective progress the store does not keep",
       %{session: session, character: character} do
    {quest_id, title, info} = quest()
    assert info.objectives != []

    BezgelorWorld.Quest.MemoryStore.save_quest(character.id, %{
      id: quest_id,
      state: 3,
      flags: 0,
      objectives: [],
      reset: nil
    })

    quest = Context.capture(session, quest_id: quest_id, entity_lookup: lookup(%{}))["quest"]
    assert quest["title"] == title
    assert quest["state"] == "completed"
    assert quest["objectives"] == []
  end

  test "a quest the character does not have is reported as such, with its title", %{
    session: session
  } do
    {quest_id, title, _} = quest()
    ctx = Context.capture(session, quest_id: quest_id, entity_lookup: lookup(%{}))

    assert ctx["quest"] == %{
             "id" => quest_id,
             "title" => title,
             "state" => "not in the quest log"
           }
  end

  test "no quest chosen means no quest section", %{session: session} do
    assert Context.capture(session, entity_lookup: lookup(%{}))["quest"] == nil
  end

  test "the target comes from the player's entity, and recent casts from the cast handler", %{
    session: session,
    character: character
  } do
    creature = %Entity{
      guid: 2000,
      type: :creature,
      name: "Pump-Action Rolf",
      level: 5,
      creature_id: 1234,
      health: 80,
      max_health: 100
    }

    Activity.cast(character.id, 111, 2000)
    Activity.cast(character.id, 222, 2000)

    ctx =
      Context.capture(Map.put(session, :entity_guid, 1000),
        entity_lookup: lookup(%{1000 => player_entity(character, 2000), 2000 => creature})
      )

    assert ctx["target"]["name"] == "Pump-Action Rolf"
    assert ctx["target"]["creature_id"] == 1234
    assert ctx["target"]["health"] == 80
    assert [%{"ability_id" => 222}, %{"ability_id" => 111}] = ctx["recent_casts"]
    assert Enum.all?(ctx["recent_casts"], &(&1["target_guid"] == 2000 and &1["ago_s"] >= 0))
  end

  test "a target that has gone is still named by its guid", %{
    session: session,
    character: character
  } do
    Activity.target(character.id, 4242)
    ctx = Context.capture(session, entity_lookup: lookup(%{}))
    assert ctx["target"] == %{"guid" => 4242, "name" => nil, "gone" => true}
  end

  test "Activity keeps ten casts and clears a target with 0", %{character: character} do
    for i <- 1..15, do: Activity.cast(character.id, i, 0)
    assert length(Activity.get(character.id).casts) == 10
    assert hd(Activity.get(character.id).casts).ability_id == 15
    Activity.target(character.id, 5)
    assert Activity.get(character.id).target_guid == 5
    Activity.target(character.id, 0)
    assert Activity.get(character.id).target_guid == nil
  end

  test "game events of this character from the 60 s before; older ones, chat and logins are left out",
       %{session: session, character: character} do
    write = fn name, attrs, ago_s ->
      at = System.os_time(:microsecond) - ago_s * 1_000_000
      :ok = Postgres.write_events([Event.to_row(Taxonomy.fetch(name), attrs, at)])
    end

    write.(:quest_completed, %{character_id: character.id, quest_id: 5, xp: 10}, 20)
    write.(:quest_completed, %{character_id: character.id, quest_id: 6, xp: 10}, 300)
    write.(:chat_message, %{character_id: character.id, channel: 4, length: 3}, 10)
    write.(:session_login, %{account_id: session.account_id, ip: "10.1.2.3", server: :auth}, 10)

    ctx = Context.capture(session, entity_lookup: lookup(%{}))
    types = Enum.map(ctx["events"], & &1["type"])
    assert types == ["quest.completed"]
    assert [%{"subject" => "quest:5"}] = ctx["events"]
  end

  test "the character's own log lines and server warnings, never another player's, with addresses redacted",
       %{session: session, character: character} do
    Logger.metadata(character_id: character.id)
    Logger.info("[Quest] mine #{character.id} from player@example.com at 192.168.1.20")
    Logger.metadata(character_id: character.id + 999_999)
    Logger.info("[Quest] someone else's line")
    Logger.metadata(character_id: nil)
    Logger.warning("[Zone] a server-side warning")
    Logger.metadata(character_id: character.id)
    Logger.info("[Chat] never kept")
    Logger.metadata(character_id: nil)
    Process.sleep(50)

    ctx = Context.capture(session, entity_lookup: lookup(%{}))
    texts = Enum.map(ctx["log"], & &1["text"])

    assert Enum.any?(texts, &String.contains?(&1, "mine #{character.id} from <email> at <ip>"))
    assert Enum.any?(texts, &String.contains?(&1, "a server-side warning"))
    refute Enum.any?(texts, &String.contains?(&1, "someone else"))
    refute Enum.any?(texts, &String.contains?(&1, "never kept"))
    refute Enum.any?(texts, &String.contains?(&1, "example.com"))
  end

  test "Unhandled message warnings of the last minutes are listed apart", %{session: session} do
    Logger.warning("[World] Unhandled message: {:client_unknown, 1}")
    Process.sleep(50)
    ctx = Context.capture(session, entity_lookup: lookup(%{}))
    assert [%{"text" => text}] = ctx["unhandled"]
    assert text =~ "Unhandled message"
  end

  test "the whole context is JSON-safe (it is stored as jsonb)", %{session: session} do
    ctx = Context.capture(session, entity_lookup: lookup(%{}))
    assert ctx == ctx |> Jason.encode!() |> Jason.decode!()
  end

  test "current_quests lists active quests by name; recent_abilities the distinct last abilities",
       %{character: character} do
    {quest_id, title, _} = accept_quest(character.id)

    assert %{id: ^quest_id, title: ^title} =
             Enum.find(Context.current_quests(character.id), &(&1.id == quest_id))

    assert Context.current_quests(nil) == []

    Activity.cast(character.id, 5, 0)
    Activity.cast(character.id, 6, 0)
    Activity.cast(character.id, 5, 0)
    assert [%{id: 5}, %{id: 6}] = Context.recent_abilities(character.id)
  end

  test "LogBuffer.redact removes e-mail and IPv4 addresses" do
    assert LogBuffer.redact("mail a.b+c@x-y.example.org and 10.0.0.255 ok") ==
             "mail <email> and <ip> ok"
  end

  test "LogBuffer.redact removes a percent-encoded e-mail, secret query values and Phoenix tokens" do
    # The portal's navigate warning logs a whole callback URL (report 21 stored one).
    url =
      ~s(navigate event to "https://example.test/auth/callback?email=someone%40example.com&token=SFMyNTY.g2gDYT1u_bAA-9.xyz-1" failed)

    redacted = LogBuffer.redact(url)

    assert redacted ==
             ~s(navigate event to "https://example.test/auth/callback?email=<redacted>&token=<redacted>" failed)

    refute redacted =~ "someone"
    refute redacted =~ "SFMyNTY"

    # An encoded address outside a query value, a bare token, and the totp callback.
    assert LogBuffer.redact("mail a.b%40x.example.org ok") == "mail <email> ok"

    assert LogBuffer.redact("sent SFMyNTY.g2gD.abc_d to the client") ==
             "sent <token> to the client"

    assert LogBuffer.redact("/auth/callback?totp_verified=7&token=abc") ==
             "/auth/callback?totp_verified=<redacted>&token=<redacted>"

    # Ordinary lines are left alone, including a percent sign and a key in a log line.
    assert LogBuffer.redact("discount 50%40 off, key=value, a=b&c=d") ==
             "discount 50%40 off, key=value, a=b&c=d"
  end
end
