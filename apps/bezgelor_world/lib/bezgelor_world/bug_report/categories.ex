defmodule BezgelorWorld.BugReport.Categories do
  @moduledoc """
  The two ways a player names what a bug is about.

  ## Chat areas

  The `/c bug` conversation asks for an *area* (docs/design/bug-reports.md). The areas are our own
  choice, in the order players see them: quest, combat or ability, item or vendor, NPC or
  creature, housing, crafting, PvP or instance, challenges, other.

  ## The client's categories (reference)

  The client's Report a Bug window offers `GameLib.GetErrorCategories()`, which is the
  `BugCategory` (10 rows) and `BugSubcategory` (38 rows) client tables with their en-US text. The
  window sends only the subcategory id (`ClientReportBug`). The table below is those rows, read
  with `tools/tbl_extractor` and `en-US.bin` (text ids 292162 to 292214 and 293617). Each
  subcategory is mapped to one of our areas, so a report from either door lands in the same
  labels (`area-quest`, ...).
  """

  @areas [
    {:quest, "Quest"},
    {:combat, "Combat or an ability"},
    {:item, "An item or a vendor"},
    {:npc, "A character in the world (NPC or creature)"},
    {:housing, "Housing"},
    {:crafting, "Crafting"},
    {:pvp_instance, "PvP or an instance"},
    {:challenge, "Challenges"},
    {:other, "Something else"}
  ]

  # {category id, category name, [{subcategory id, subcategory name, our area}]}
  @client [
    {1, "Art", [{1, "World", :other}, {2, "Map/Minimap", :other}, {3, "Props", :other}, {4, "Other", :other}]},
    {2, "Audio", [{5, "Sound effects", :other}, {6, "Music", :other}, {7, "Other", :other}]},
    {3, "Character", [{8, "Skills and abilities", :combat}, {9, "Animation", :combat}, {10, "Other", :other}]},
    {4, "Creature/NPC",
     [{11, "Art/Animation", :npc}, {12, "Combat", :combat}, {13, "Text/Dialog", :npc}, {14, "Other", :npc}]},
    {5, "Economy",
     [{15, "Vendors", :item}, {16, "Items/Rewards", :item}, {17, "Tradeskills", :crafting}, {18, "Other", :item}]},
    {6, "Housing", [{38, "Other", :housing}]},
    {7, "Quest",
     [
       {19, "Cannot complete", :quest},
       {20, "Not marked on map/mini-map", :quest},
       {21, "Quest text", :quest},
       {22, "Quest reward", :quest},
       {23, "Other", :quest}
     ]},
    {8, "Technical Issues",
     [{24, "Performance", :other}, {25, "Connection", :other}, {26, "Crashes", :other}, {27, "Other", :other}]},
    {9, "UI",
     [
       {28, "Chat", :other},
       {29, "Datachron", :other},
       {30, "Quest Tracker", :quest},
       {31, "Action Bar", :combat},
       {32, "Codex", :other},
       {33, "Character Panel", :other},
       {34, "Inventory", :item},
       {35, "Tooltips", :other},
       {36, "Other", :other}
     ]},
    {10, "Other", [{37, "Please describe the issue.", :other}]}
  ]

  @subs for {cat_id, cat_name, subs} <- @client,
            {id, name, area} <- subs,
            into: %{},
            do: {id, %{id: id, name: name, category_id: cat_id, category: cat_name, area: area}}

  @doc "The chat areas in the order they are listed: `[{atom, label}]`."
  @spec areas() :: [{atom(), String.t()}]
  def areas, do: @areas

  @doc "The area atom for the number a player typed (1-based), or `:error`."
  @spec area_by_number(integer()) :: {:ok, atom()} | :error
  def area_by_number(n) when is_integer(n) and n >= 1 and n <= length(@areas) do
    {:ok, @areas |> Enum.at(n - 1) |> elem(0)}
  end

  def area_by_number(_), do: :error

  @doc "An area's label, for lists and the portal."
  @spec area_label(atom() | String.t()) :: String.t()
  def area_label(area) do
    area = if is_binary(area), do: safe_atom(area), else: area

    case List.keyfind(@areas, area, 0) do
      {_, label} -> label
      nil -> to_string(area)
    end
  end

  defp safe_atom(string) do
    Enum.find_value(@areas, :other, fn {a, _} -> if Atom.to_string(a) == string, do: a end)
  end

  @doc "The client's categories: `[{id, name, [%{id, name, area}]}]`."
  @spec client_categories() :: list()
  def client_categories do
    for {id, name, subs} <- @client do
      {id, name, for({sid, sname, area} <- subs, do: %{id: sid, name: sname, area: area})}
    end
  end

  @doc "A client subcategory (`%{id, name, category_id, category, area}`), or nil."
  @spec subcategory(integer()) :: map() | nil
  def subcategory(id), do: Map.get(@subs, id)

  @doc "The area a client subcategory belongs to (`:other` for an id the table does not have)."
  @spec area_for_subcategory(integer()) :: atom()
  def area_for_subcategory(id) do
    case subcategory(id) do
      %{area: area} -> area
      nil -> :other
    end
  end
end
