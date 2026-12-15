defmodule BezgelorWorld.BugReport.Challenges do
  @moduledoc """
  The reporting player's challenge picker and the state of one challenge when the report
  is filed. A challenge may end while the player types, or never have unlocked at all.
  """

  alias BezgelorData.Names
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.Instance

  # Match the chat quest list and keep the Field Kit reply small.
  @limit 15

  @doc "A known Challenge table id that fits the client's 14-bit challenge id."
  @spec valid_id?(term()) :: boolean()
  def valid_id?(id), do: not is_nil(row(id))

  defp row(id) when is_integer(id) and id in 1..0x3FFF do
    case BezgelorData.get_challenge(id) do
      {:ok, challenge} -> challenge
      :error -> nil
    end
  end

  defp row(_), do: nil

  defp title(c), do: Names.text_or(c.localizedTextIdName, "Challenge #{c.id}")

  @doc "Running challenges, then recent cooldowns, local unlocks and other unlocks."
  @spec choices(map()) :: [%{id: integer(), title: String.t(), active: boolean()}]
  def choices(session) do
    case player(session) do
      %{challenges: s, zones: zones} ->
        areas = Challenge.area_index()
        local = Enum.flat_map(zones || [session[:zone_id]], &Map.get(areas, &1, []))
        now = System.system_time(:millisecond)

        s.records
        |> Enum.filter(fn {_id, r} -> r.unlocked end)
        |> Enum.sort_by(fn {id, r} ->
          cond do
            run = s.active[id] -> {0, -run.started_at, id}
            (r.cooldown_until || 0) > now -> {1, -r.cooldown_until, id}
            id in local -> {2, 0, id}
            true -> {3, 0, id}
          end
        end)
        |> Stream.flat_map(fn {id, _} ->
          case row(id) do
            nil -> []
            c -> [%{id: id, title: title(c), active: Challenge.active?(s, id)}]
          end
        end)
        |> Enum.take(@limit)

      nil ->
        []
    end
  end

  @doc "One challenge's identity and, when the player is still in the zone, server state."
  @spec capture(map(), term()) :: map() | nil
  def capture(session, id) do
    if c = row(id) do
      info = %{"id" => id, "title" => title(c), "active" => nil}

      case player(session) do
        %{challenges: s} -> snapshot(info, s, id)
        nil -> info
      end
    end
  end

  defp snapshot(info, s, id) do
    entry = Challenge.entry(s, id, System.system_time(:millisecond))

    snapshot =
      Map.merge(info, %{
        "active" => entry.activated,
        "unlocked" => entry.unlocked,
        "completion_count" => entry.completion_count,
        "last_tier" => entry.last_reward_tier,
        "failure_count" => s.records[id][:failure_count] || 0,
        "cooldown_ms" => entry.time_cooldown_dt
      })

    if entry.activated do
      Map.merge(snapshot, %{
        "count" => run_count(s.active[id], entry.current_count),
        "goal" => entry.goal_count,
        "tier" => entry.current_tier,
        "remaining_ms" => entry.time_activated_dt,
        "left_area" => entry.left_area
      })
    else
      snapshot
    end
  end

  # The run's own count: a Combat challenge's is weighted (a Fodder kill adds a part of 1), and
  # CurrentCount, whole, can read 0 after two kills. A whole count is written without ".0".
  defp run_count(%{count: n}, _current) when is_float(n) and n == trunc(n), do: trunc(n)
  defp run_count(%{count: n}, _current) when is_float(n), do: Float.round(n, 6)
  defp run_count(%{count: n}, _current) when is_integer(n), do: n
  defp run_count(_run, current), do: current

  defp player(session) do
    with world when is_integer(world) <- session[:world_id],
         guid when is_integer(guid) <- session[:entity_guid],
         id when is_integer(id) <- session[:character_id],
         zone = {world, session[:instance_id] || 1},
         %{character_id: ^id} = player <- Instance.activity(zone, {:player_challenges, guid}) do
      player
    else
      _ -> nil
    end
  catch
    :exit, _ -> nil
  end

  @doc "A stored challenge's title and id, or nil for an unselected challenge."
  @spec label(map() | nil) :: String.t() | nil
  def label(%{"id" => id} = c) do
    case c["title"] do
      title when is_binary(title) and title != "" ->
        if title == "Challenge #{id}", do: title, else: "#{title} (id #{id})"

      _ ->
        "Challenge #{id}"
    end
  end

  def label(_), do: nil

  @doc "The challenge's progress at filing time, for the tracker and portal."
  @spec summary(map() | nil) :: String.t()
  def summary(%{"active" => true} = c) do
    "Active, progress #{c["count"] || "?"}/#{c["goal"] || "?"}, tier #{c["tier"] || "?"}, " <>
      "#{c["remaining_ms"] || "?"} ms left" <>
      if(c["left_area"], do: ", outside the area", else: "")
  end

  def summary(%{"active" => false}), do: "Inactive"
  def summary(_), do: "State unavailable"
end
