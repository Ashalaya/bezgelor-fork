defmodule BezgelorWorld.Lore.ViewCommandsTest do
  @moduledoc "The portal's view of a character's lore and the GM chat commands."
  use ExUnit.Case, async: false

  alias BezgelorWorld.Lore.{Commands, View}
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Engine, MemoryStore}

  @character_id 7301

  defp engine(lore \\ %{}) do
    Engine.new(
      @character_id,
      "Viewer",
      %{level: 3, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426, world_zone_id: 35},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}, lore: lore}
    )
  end

  describe "View" do
    test "a character's own datacubes and volumes by name, and a search over all of them" do
      state = engine(%{datacubes: [%{kind: 0, datacube_id: 5, progress: 0x7FFF_FFFF}, %{kind: 2, datacube_id: 39, progress: 1}]})

      own = View.datacubes(state)
      assert [%{kind: :datacube, id: 5, status: :complete, type: "Datacube"}, %{kind: :volume, id: 39, status: :complete}] = own
      assert Enum.all?(own, &(&1.name != ""))

      found = View.datacubes(state, "Primal Disruptor")
      assert [%{id: 5, status: :complete}] = Enum.filter(found, &(&1.kind == :datacube))

      none = View.datacubes(engine(), "Primal Disruptor")
      assert [%{id: 5, status: :none}] = Enum.filter(none, &(&1.kind == :datacube))
    end

    test "a tale shows its parts" do
      state = engine(%{datacubes: [%{kind: 0, datacube_id: 828, progress: 2}]})
      assert [%{id: 828, status: :partial, parts: "1/2", type: "Tale"}] = View.datacubes(state)
    end

    test "archive articles with their entries" do
      state = engine(%{archive: [%{article_id: 2, unlocked_flags: 0x8000_0001, viewed_flags: 0}]})
      assert [%{id: 2, status: :partial, entries: [first, _, _], viewed?: false}] = View.articles(state)
      assert first.unlocked?
      assert [%{id: 2}] = View.articles(engine(), "Skeech") |> Enum.filter(&(&1.id == 2))
    end

    test "zones, tutorials and the summary" do
      state = engine(%{tutorials: [332]})
      zones = View.zones(state)
      assert Enum.any?(zones, &(&1.map_zone_id == 1 and &1.name =~ "Northern"))
      assert [%{id: 332}] = View.tutorials(state)
      refute Enum.any?(View.unsent(state), &(&1.id == 332))
      assert Enum.any?(View.unsent(state), &(&1.id == 233))
      assert %{datacubes: 0, tales: 0, volumes: 0, articles: 0, entries: 0} = View.summary(state)
    end
  end

  describe "GM commands" do
    setup do
      # Starting a tracker reads the character's tradeskills: on this test's own connection, not one
      # another test is about to close.
      owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
      MemoryStore.reset(@character_id)
      test = self()

      conn =
        spawn(fn ->
          loop = fn loop ->
            receive do
              {:"$gen_cast", {:send_packet, opcode, _}} -> send(test, {:sent, opcode})
            end

            loop.(loop)
          end

          loop.(loop)
        end)

      {:ok, _} =
        Progress.start_tracker(conn, %{id: @character_id, name: "Viewer", level: 3, race: 1, class: 1, faction_id: 167, active_path: 0, world_id: 426, world_zone_id: 35})

      on_exit(fn ->
        Progress.stop(@character_id)
        MemoryStore.reset(@character_id)
        Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
      end)

      session = %{character_id: @character_id, guid: 0x2000_0001, position: {1.0, 2.0, 3.0}, race: 1, faction_id: 167, zone_id: 35, world_id: 426}
      {:ok, conn: conn, session: session}
    end

    test "datacube grant, list and revoke", %{session: s, conn: c} do
      assert Commands.run("datacube", ["grant", "5"], s, c) == "Granted datacube 5."
      assert Commands.run("datacube", ["list"], s, c) =~ "Datacubes: 1"
      assert Commands.run("datacube", ["volume", "39"], s, c) == "Granted journal volume 39."
      assert Commands.run("datacube", ["revoke", "5"], s, c) == "Revoked datacube 5."
      assert Commands.run("datacube", ["revoke", "5"], s, c) =~ "Refused: nothing to remove"
      assert Commands.run("datacube", ["grant", "999999"], s, c) =~ "no such datacube"
      assert Commands.run("datacube", ["grant", "x"], s, c) =~ "must be a number"
      assert Commands.run("datacube", [], s, c) =~ "Usage"
    end

    test "archive", %{session: s, conn: c} do
      assert Commands.run("archive", ["unlock", "3"], s, c) == "Unlocked archive entry 3."
      assert Commands.run("archive", ["list"], s, c) =~ "1 articles, 1 entries"
      assert Commands.run("archive", ["unlock", "999999"], s, c) =~ "no such archive entry"
      assert Commands.run("archive", ["revoke", "2"], s, c) == "Revoked archive article 2."
    end

    test "map and zone completion", %{session: s, conn: c} do
      assert Commands.run("map", ["info"], s, c) =~ "Zone map 1: 0% revealed"
      assert Commands.run("map", ["reveal"], s, c) == "Revealed zone map 1."
      assert Commands.run("map", ["info"], s, c) =~ "100% revealed"
      assert Commands.run("zonecompletion", [], s, c) =~ "Zone 1: "
      assert Commands.run("map", ["hide", "all"], s, c) == "Hid every zone map."
      assert Commands.run("map", ["hide", "999"], s, c) == "Hid zone map 999."
    end

    test "tutorials", %{session: s, conn: c} do
      assert Commands.run("tutorial", ["send", "332"], s, c) == "Sent tutorial 332."
      assert Commands.run("tutorial", ["list"], s, c) =~ "332"
      assert Commands.run("tutorial", ["send", "999999"], s, c) =~ "no such tutorial"
      assert Commands.run("tutorial", ["reset"], s, c) =~ "again"
    end

    test "without a character" do
      assert Commands.run("datacube", ["list"], %{character_id: nil}, self()) == "No character."
    end
  end
end
