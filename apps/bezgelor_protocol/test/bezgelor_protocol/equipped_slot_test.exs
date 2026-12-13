defmodule BezgelorProtocol.EquippedSlotTest do
  use ExUnit.Case, async: true

  alias BezgelorProtocol.EquippedSlot

  test "ItemSlot ids map to EquippedItem indexes" do
    # ArmorChest -> Chest 0, ArmorLegs -> Legs 1, ArmorFeet -> Feet 4,
    # WeaponPrimary -> 16, ArmorShields -> Shields 15
    assert {:ok, 0} = EquippedSlot.from_item_slot(1)
    assert {:ok, 1} = EquippedSlot.from_item_slot(2)
    assert {:ok, 4} = EquippedSlot.from_item_slot(5)
    assert {:ok, 16} = EquippedSlot.from_item_slot(20)
    assert {:ok, 15} = EquippedSlot.from_item_slot(43)
  end

  test "unknown or unequippable slots" do
    assert :error = EquippedSlot.from_item_slot(999_999)
  end

  # The gathering tool (Tool slot, EquippedItem 6; Novice's Laser Pickaxe 12631, Item2Type 201, ItemSlot
  # 7 WeaponTool) is held in the hand while it is worn: its item visual is part of every visual set,
  # as the primary weapon's is. Without it the tool is never sent to anyone (report 1690, 1881).
  test "the gathering tool in the Tool slot is an item visual in its WeaponTool slot" do
    assert EquippedSlot.visual?(6)
    assert [{7, display_id}] = EquippedSlot.visuals([%{slot: 6, item_id: 12_631}])
    assert display_id > 0
  end
end
