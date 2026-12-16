defmodule BezgelorProtocol.OpcodeTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{Opcode, PacketRegistry}

  describe "to_integer/1" do
    test "returns NexusForever values for canonical opcodes" do
      assert Opcode.to_integer(:server_hello) == 0x0003
      assert Opcode.to_integer(:server_auth_encrypted) == 0x0076
      assert Opcode.to_integer(:client_hello_auth) == 0x0592
      assert Opcode.to_integer(:client_cast_spell) == 0x009A
      assert Opcode.to_integer(:server_spell_start) == 0x07FF
      assert Opcode.to_integer(:server_spell_go) == 0x07F4
      assert Opcode.to_integer(:server_entity_destroy) == 0x0355
    end

    test "resolves legacy aliases" do
      assert Opcode.to_integer(:client_hello_auth_realm) == 0x0592
      assert Opcode.to_integer(:server_world_enter) == 0x00AD
      assert Opcode.to_integer(:server_quest_list) == 0x035F
    end

    test "raises for invented opcodes" do
      assert_raise ArgumentError, fn -> Opcode.to_integer(:server_telegraph) end
      assert Opcode.fetch(:server_telegraph) == :error
      refute Opcode.known?(:client_set_target)
    end
  end

  describe "from_integer/1" do
    test "returns canonical atom" do
      assert Opcode.from_integer(0x0003) == {:ok, :server_hello}
      assert Opcode.from_integer(0x0076) == {:ok, :server_auth_encrypted}
      assert Opcode.from_integer(0x0592) == {:ok, :client_hello_auth}
      assert Opcode.from_integer(0x07DF) == {:ok, :client_realm_select}
    end

    test "returns error for unknown opcode" do
      assert Opcode.from_integer(0xFFFF) == {:error, :unknown_opcode}
    end
  end

  describe "name/1" do
    test "returns NexusForever name" do
      assert Opcode.name(:server_hello) == "ServerHello"
      assert Opcode.name(:client_hello_auth_realm) == "ClientHelloAuth"
      assert Opcode.name(0x07FF) == "ServerSpellStart"
      assert Opcode.name(0xFFFF) == "Unknown(0xFFFF)"
    end
  end

  test "every default handler is registered on a real opcode" do
    for {opcode, handler} <- PacketRegistry.defaults() do
      assert Opcode.known?(opcode), "#{inspect(handler)} registered on unknown opcode #{opcode}"
    end
  end

  # Dispatch turns the number into an atom with from_integer/1 and looks the handler up by
  # that atom, so a handler is only reachable if its atom and the number's atom agree.
  test "every default handler is reachable by its number" do
    for {opcode, handler} <- PacketRegistry.defaults() do
      assert {:ok, atom} = Opcode.from_integer(Opcode.to_integer(opcode))

      assert PacketRegistry.defaults()[Opcode.canonical(atom)] == handler,
             "#{inspect(handler)} on #{opcode}: the number arrives as #{atom}"
    end
  end

  # Modules with an opcode/0 that is no message number: the early movement model
  # (`:client_movement`), registered for no number (movement arrives as ClientEntityCommand).
  @not_on_the_wire [BezgelorProtocol.Packets.World.ClientMovement]

  test "every packet module's opcode round-trips through its number" do
    {:ok, modules} = :application.get_key(:bezgelor_protocol, :modules)

    packets =
      for module <- modules -- @not_on_the_wire,
          Code.ensure_loaded?(module),
          function_exported?(module, :opcode, 0),
          do: {module, module.opcode()}

    assert length(packets) > 100

    for {module, opcode} <- packets do
      assert {:ok, value} = Opcode.fetch(opcode), "#{inspect(module)}: unknown opcode #{opcode}"

      assert Opcode.from_integer(value) == {:ok, Opcode.canonical(opcode)},
             "#{inspect(module)}: #{opcode} arrives as #{inspect(Opcode.from_integer(value))}"
    end
  end

  test "krakal's names for numbers NexusForever does not name yet" do
    assert Opcode.from_integer(0x0459) == {:ok, :client_zone_map_ping}
    assert Opcode.from_integer(0x045A) == {:ok, :server_zone_map_ping}
    assert Opcode.from_integer(0x0461) == {:ok, :server_quest_share_result}
    assert Opcode.from_integer(0x0101) == {:ok, :server_force_resurrect}
    assert Opcode.name(0x0438) == "ServerGroupMemberOrderChanged"

    # The spline placeholders resolve to their names.
    assert Opcode.from_integer(0x081A) == {:ok, :server_spline_add}
    assert Opcode.to_integer(:server081b) == 0x081B
    assert Opcode.canonical(:server081c) == :server_spline_remove
  end

  test "names read from the client's own handlers" do
    assert Opcode.from_integer(0x0110) == {:ok, :server_unit_generic_error}
    assert Opcode.name(0x0110) == "ServerUnitGenericError"
    assert Opcode.from_integer(0x043A) == {:ok, :server_group_mentor_left_aoi}
    assert Opcode.name(0x043A) == "ServerGroupMentorLeftAOI"
    assert Opcode.from_integer(0x0897) == {:ok, :server_unit_evaded}
    assert Opcode.name(0x0897) == "ServerUnitEvaded"
  end

  describe "names NexusForever gave later" do
    # Numbers we named first, or whose earlier NexusForever name our code uses, keep our atom;
    # NexusForever's current name resolves to the same number.
    @kept [
      {0x007E, :server_item_modified, :server_item_trade_partners},
      {0x014C, :client_repair_items, :client_item_repair},
      {0x014D, :server_repair_completed, :server_item_repair_completed},
      {0x01A7, :server_item_durability_update, :server_item_durability},
      {0x0129, :server_unlock_mount, :server_unlock_mount_notification},
      {0x015E, :client_item_use_loot_bag, :client_item_loot},
      {0x0635, :server0635, :bi0635}
    ]

    test "keep our atom for the number" do
      for {value, ours, _theirs} <- @kept do
        assert Opcode.from_integer(value) == {:ok, ours}
        assert Opcode.to_integer(ours) == value
      end
    end

    test "resolve to our atom" do
      for {value, ours, theirs} <- @kept do
        assert Opcode.canonical(theirs) == ours
        assert Opcode.to_integer(theirs) == value
      end

      assert Opcode.to_integer(:client_unknown_0x0635) == 0x0635
      refute :server_item_trade_partners in Opcode.all()
      assert :server_item_modified in Opcode.all()
    end
  end
end
