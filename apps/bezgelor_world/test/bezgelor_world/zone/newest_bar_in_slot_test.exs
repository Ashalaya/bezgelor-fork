defmodule BezgelorWorld.Zone.NewestBarInSlotTest do
  @moduledoc """
  Two lasting ActionBarSet effects in one bar slot: the client shows the bar it was sent last, so a press
  of a button is read from that bar (`PlayerAuras.shown_bar/2`), whatever the order of the auras' ids. The
  bars are "Project Fears" (26722, set 138, four buttons) and "Instruct XAS" (26544, set 131, three), both
  in the floating slot (7).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Spell.PlayerProperties
  alias BezgelorWorld.Zone.PlayerAuras

  @guid 0x2000_0001
  @slot 7
  @fears 26_722
  @fears_bar 138
  @instruct 26_544
  @instruct_bar 131
  # The fourth button: set 138 has one, set 131 has none.
  @fourth 3

  defp aura(spell4_id, id, set, extra \\ %{}) do
    Map.merge(
      %{
        effect_unique_id: id,
        effect_id: 1,
        spell4_id: spell4_id,
        type: 23,
        cc_state: nil,
        caster_guid: @guid,
        cast_id: id,
        duration: 0,
        action_bar: %{shortcut_set: @slot, set_id: set}
      },
      extra
    )
  end

  defp add(info, aura, now) do
    {info, out, _} = PlayerAuras.apply(info, @guid, aura, now)
    {info, sent(out)}
  end

  defp remove(info, spell4_id) do
    {info, out, _} = PlayerAuras.remove(info, @guid, {:spell4, spell4_id}, :removed)
    {info, sent(out)}
  end

  # The sets shown in the slot by the packets, in order (0 hides it).
  defp sent(out) do
    for packet <- out, {:server_show_action_bar, bin} <- [opcode_and_payload(packet)] do
      {:ok, @slot, reader} = PacketReader.read_bits(PacketReader.new(bin), 4)
      {:ok, set, _reader} = PacketReader.read_bits(reader, 14)
      set
    end
  end

  defp opcode_and_payload({_to, opcode, bin}), do: {opcode, bin}
  defp opcode_and_payload({opcode, bin}), do: {opcode, bin}

  defp new,
    do: %{
      auras: %{},
      vitals: %{},
      properties: PlayerProperties.base(1, 6),
      character: %{class: 1}
    }

  test "the bar put up last is the one pressed, and the older one is back when it ends" do
    {info, [@fears_bar]} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {both, [@instruct_bar]} = add(info, aura(@instruct, 2, @instruct_bar), 10)
    assert PlayerAuras.shown_bar(both, @slot) == @instruct_bar

    {left, [@fears_bar]} = remove(both, @instruct)
    assert PlayerAuras.shown_bar(left, @slot) == @fears_bar
    assert {_, [0]} = remove(left, @fears)
  end

  test "the older bar's end leaves the bar on show as it is" do
    {info, _} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {both, _} = add(info, aura(@instruct, 2, @instruct_bar), 10)

    {left, sets} = remove(both, @fears)
    assert Enum.uniq(sets) == [@instruct_bar], "no other set, and no hide, in between"
    assert PlayerAuras.shown_bar(left, @slot) == @instruct_bar
  end

  test "an aura cast again brings its bar to the front, on show and for the press" do
    {info, _} = add(new(), aura(@fears, 1, @fears_bar), 0)
    {info, _} = add(info, aura(@instruct, 2, @instruct_bar), 10)
    {again, sets} = add(info, aura(@fears, 3, @fears_bar), 20)

    assert List.last(sets) == @fears_bar
    assert Enum.uniq(sets) == [@fears_bar], "the other bar does not show in between"
    assert PlayerAuras.shown_bar(again, @slot) == @fears_bar
  end

  test "an effect that lands late counts from when it landed, not from its id" do
    # Thirteen ActionBarSet rows have a delay (36484: 500 ms).
    {info, _} = add(new(), aura(@instruct, 2, @instruct_bar), 10)
    {both, [@fears_bar]} = add(info, aura(@fears, 1, @fears_bar), 500)
    assert PlayerAuras.shown_bar(both, @slot) == @fears_bar
  end

  test "with many auras too, whose map has no order" do
    auras =
      for id <- 1..80, into: %{} do
        {id, aura(id, id, 200 + id, %{applied_at: rem(id * 37, 80)})}
      end

    newest = Enum.find(1..80, &(rem(&1 * 37, 80) == 79))
    assert PlayerAuras.shown_bar(%{auras: auras}, @slot) == 200 + newest
  end

  for {first, second, answer} <- [{@fears, @instruct, :none}, {@instruct, @fears, :cast}] do
    test "in a zone: #{second} over #{first}, the fourth button answers #{answer}" do
      zone = start_zone()
      conn = connection()
      guid = enter(zone, conn)
      collect_packets(300)

      for spell <- [unquote(first), unquote(second)] do
        Instance.cast_spell(zone, guid, %{
          spell4_id: spell,
          target_id: guid,
          user_initiated: false
        })

        set = if spell == @fears, do: @fears_bar, else: @instruct_bar
        assert set in sent(collect_packets(500)), "bar #{set} is not shown"
      end

      button = %{set: @slot, index: @fourth, target: guid, position: nil, client_cast_id: 1}
      assert Instance.bar_button(zone, guid, button) == unquote(answer)
    end
  end
end
