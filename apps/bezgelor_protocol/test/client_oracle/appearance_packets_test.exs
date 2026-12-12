defmodule BezgelorProtocol.ClientOracle.AppearancePacketsTest do
  @moduledoc """
  Costume, dye and pet packets, checked against the client's parser: each is
  accepted whole and rejected when cut short.
  """
  use ExUnit.Case, async: true

  import Bitwise

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerCostume,
    ServerCostumeItemList,
    ServerCostumeItemUnlock,
    ServerCostumeItemUnlockMultiple,
    ServerCostumeList,
    ServerCostumeSaveResult,
    ServerEntityBoneUpdate,
    ServerPetClearFlair,
    ServerPetCustomisation,
    ServerPetCustomisationFailed,
    ServerPetCustomisationList,
    ServerUnlockPetFlair,
    ServerUnlockVanityPet
  }

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)

    if payload != <<>> do
      assert {:error, _} = ClientOracle.accepts?(opcode, cut(payload))
    end

    payload
  end

  defp costume(index) do
    %{
      index: index,
      visibility_mask: 0xFFFFFFFF,
      items: %{
        0 => %{item2_id: 81359, dye_data: 0x8000_0000 ||| 0x401},
        2 => %{item2_id: 81344, dye_data: 0},
        6 => %{item2_id: 70001, dye_data: 7}
      }
    }
  end

  test "ServerCostume is 514 bits" do
    payload = check(:server_costume, ServerCostume, %ServerCostume{costume: costume(1)})
    assert byte_size(payload) == 65
  end

  test "ServerCostumeList: none, and several" do
    check(:server_costume_list, ServerCostumeList, %ServerCostumeList{costumes: []})
    check(:server_costume_list, ServerCostumeList, %ServerCostumeList{costumes: [costume(0), costume(3)]})
  end

  test "ServerCostumeSaveResult, every result" do
    for result <- ~w(saved invalid_costume_index costume_index_not_unlocked invalid_mannequin_index
                     unknown_mannequin_error item_not_unlocked invalid_item unusable_item invalid_dye
                     dye_not_unlocked not_enough_tokens insufficient_funds unknown_error saving)a do
      check(:server_costume_save_result, ServerCostumeSaveResult, %ServerCostumeSaveResult{index: 2, result: result})
    end
  end

  test "ServerCostumeItemUnlock, every result" do
    for result <- ~w(unlock_success already_known out_of_space unknown_failure forget_item_success
                     forget_item_failed failed_prerequisites insufficient_credits item_in_use
                     item_not_known unlock_requested forget_requested invalid_item)a do
      check(:server_costume_item_unlock, ServerCostumeItemUnlock, %ServerCostumeItemUnlock{item2_id: 81359, result: result})
    end
  end

  test "ServerCostumeItemUnlockMultiple and ServerCostumeItemList" do
    check(:server_costume_item_unlock_multiple, ServerCostumeItemUnlockMultiple, %ServerCostumeItemUnlockMultiple{
      result: :unlock_success,
      item2_ids: [1, 2, 3]
    })

    check(:server_costume_item_list, ServerCostumeItemList, %ServerCostumeItemList{item2_ids: []})
    check(:server_costume_item_list, ServerCostumeItemList, %ServerCostumeItemList{item2_ids: [81359, 81344]})
  end

  test "ServerPetCustomisationList: nothing, and with flair and customisations" do
    check(:server_pet_customisation_list, ServerPetCustomisationList, %ServerPetCustomisationList{})

    check(:server_pet_customisation_list, ServerPetCustomisationList, %ServerPetCustomisationList{
      unlocked_bits: [127, 126, 0, 511],
      customisations: [
        %{type: 0, object_id: 3, name: "Beep", flairs: [1, 2, 0, 0]},
        %{type: 2, object_id: 38544, name: "", flairs: [0, 0, 0, 9]}
      ]
    })
  end

  test "the flair set puts bit n at byte n div 8, most significant bit first" do
    set = ServerPetCustomisationList.bitset([0, 7, 8, 511, 600])
    assert byte_size(set) == 64
    assert <<0b1000_0001, 0b1000_0000, _::binary-size(61), 0b0000_0001>> = set
  end

  test "ServerPetCustomisation with a long name" do
    check(:server_pet_customisation, ServerPetCustomisation, %ServerPetCustomisation{
      pet: %{type: 1, object_id: 2823, name: String.duplicate("Pet", 20), flairs: [1, 2, 3, 4]}
    })
  end

  test "ServerPetCustomisationFailed, every reason" do
    for reason <- ~w(not_unlocked pet_type_not_supported unknown_flair_type invalid_object invalid_flair invalid_slot invalid_name)a do
      check(:server_pet_customisation_failed, ServerPetCustomisationFailed, %ServerPetCustomisationFailed{
        reason: reason,
        type: 1,
        pet_unit_id: 0x6000_0001,
        slot: 2,
        flair_id: 40
      })
    end
  end

  test "a vanity pet entity (ServerEntityCreate, entity type 24)" do
    pet = fn flags ->
      BezgelorProtocol.Packets.World.ServerEntityCreate.vanity_pet(%{
        guid: 0x4000_0123,
        creature_id: 69_027,
        owner_id: 0x2000_0001,
        display_info: 24_065,
        position: {1000.0, 10.0, 1000.0},
        rotation: {0.5, 0.0, 0.0},
        faction: 167,
        create_flags: flags
      })
    end

    check(:server_entity_create, BezgelorProtocol.Packets.World.ServerEntityCreate, pet.(0x01))
    check(:server_entity_create, BezgelorProtocol.Packets.World.ServerEntityCreate, pet.(0x02))
  end

  test "ServerPlayerCreate with character entitlements" do
    packet =
      BezgelorProtocol.Packets.World.ServerPlayerCreate.from_character(
        %{total_xp: 0, rest_bonus_xp: 0, class: 1, active_spec: 0, faction_id: 167, active_costume_index: 2},
        [],
        %{},
        [],
        [{3, 2}, {12, 10}]
      )

    check(:server_player_create, BezgelorProtocol.Packets.World.ServerPlayerCreate, packet)
  end

  test "ServerUnlockPetFlair, ServerUnlockVanityPet, ServerPetClearFlair" do
    check(:server_unlock_pet_flair, ServerUnlockPetFlair, %ServerUnlockPetFlair{pet_flair_id: 335})
    check(:server_unlock_vanity_pet, ServerUnlockVanityPet, %ServerUnlockVanityPet{spell4_id: 78_178})
    check(:server_pet_clear_flair, ServerPetClearFlair, %ServerPetClearFlair{})
  end

  test "ServerEntityBoneUpdate (a stylist's new face and body sliders)" do
    check(:server_entity_bone_update, ServerEntityBoneUpdate, %ServerEntityBoneUpdate{
      unit_id: 0x2001,
      bones: [0.25, -1.5, 0.0, 3.0]
    })

    check(:server_entity_bone_update, ServerEntityBoneUpdate, %ServerEntityBoneUpdate{
      unit_id: 7,
      bones: []
    })
  end
end
