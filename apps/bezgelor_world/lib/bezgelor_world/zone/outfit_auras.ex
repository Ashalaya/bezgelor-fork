defmodule BezgelorWorld.Zone.OutfitAuras do
  @moduledoc """
  A player's DisguiseOutfit auras (Spell4 effect 112): the Creature2OutfitInfo each names (`:outfit_info`, dataBits00) is worn
  over the player's gear while it lasts, slot by slot (`BezgelorData.Store.outfit_visuals/1`): Fragment Zero's Space Helmet
  (Spell4 77905 and 78215, outfit 9286: AMR_Helm_ShipHand_Bubble_Head in ArmorHead).

  The client is told with ServerEntityVisualUpdate when such an aura comes or goes (`aura_events/3`), and every later
  create and visual update of the player carries it (`overlay/2`).
  """

  alias BezgelorWorld.EquipmentRefresh

  @doc "The visuals `{slot, display_id, colour_set_id, dye_data}` with the outfits of the player's DisguiseOutfit auras over them."
  @spec overlay([tuple()], map() | nil) :: [tuple()]
  def overlay(visuals, info) do
    Enum.reduce(outfit_visuals(info), visuals, fn {slot, display, colour}, acc ->
      visual = {slot, display, colour, 0}

      if List.keymember?(acc, slot, 0),
        do: List.keyreplace(acc, slot, 0, visual),
        else: acc ++ [visual]
    end)
  end

  @doc "The item visuals of the player's DisguiseOutfit auras, oldest aura first."
  @spec outfit_visuals(map() | nil) :: [{non_neg_integer(), non_neg_integer(), non_neg_integer()}]
  def outfit_visuals(%{auras: auras}) do
    for aura <- aura_list(auras), id = Map.get(aura, :outfit_info), is_integer(id) and id > 0,
        visual <- BezgelorData.Store.outfit_visuals(id),
        do: visual
  end

  def outfit_visuals(_info), do: []

  @doc "A DisguiseOutfit aura came or went: the zone sees the player's visuals again."
  @spec aura_events(map(), non_neg_integer(), list()) :: map()
  def aura_events(state, guid, events) do
    if Enum.any?(events, &outfit_event?/1),
      do: EquipmentRefresh.refresh_visuals(state, guid),
      else: state
  end

  defp outfit_event?({:added, aura}), do: outfit?(aura)
  defp outfit_event?({:removed, aura, _reason}), do: outfit?(aura)
  defp outfit_event?(_event), do: false

  defp outfit?(aura), do: is_map(aura) and (Map.get(aura, :outfit_info) || 0) > 0

  defp aura_list(auras) when is_map(auras), do: auras |> Map.values() |> List.flatten() |> Enum.filter(&is_map/1)
  defp aura_list(auras) when is_list(auras), do: auras |> List.flatten() |> Enum.filter(&is_map/1)
  defp aura_list(_auras), do: []
end
