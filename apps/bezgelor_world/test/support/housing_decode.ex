defmodule BezgelorWorld.HousingDecode do
  @moduledoc """
  Test helper: reads the two housing messages that carry a plot's build state the
  way the client does (`0x1404baf60` and `0x1404bb2f0`), plus the client's
  loading-gate predicate over the plots (`0x1405b19b0`).
  """

  alias BezgelorProtocol.PacketReader

  @doc "ServerHousingPlots payload -> `[%{index, plug, facing, plot_info, state, stage, start_time_bits}]`."
  def plots(data) do
    r = PacketReader.new(data)
    {r, _realm} = bits(r, 14)
    {r, _id} = bits(r, 64)
    {r, count} = bits(r, 32)

    {_r, plots} =
      Enum.reduce(1..count//1, {r, []}, fn _, {r, acc} ->
        {r, index} = bits(r, 32)
        {r, plug} = bits(r, 32)
        {r, facing} = bits(r, 32)
        {r, plot_info} = bits(r, 32)
        r = Enum.reduce(1..10, r, fn _, r -> elem(bits(r, 32), 0) end)
        {r, _charges} = bits(r, 32)
        {r, _upkeep_time} = bits(r, 32)
        {r, state} = bits(r, 3)
        {r, stage} = bits(r, 32)
        {r, _bonus} = bits(r, 32)
        {r, start} = bits(r, 32)

        {r,
         [
           %{
             index: index,
             plug: plug,
             facing: facing,
             plot_info: plot_info,
             state: state,
             stage: stage,
             start_time_bits: start
           }
           | acc
         ]}
      end)

    Enum.reverse(plots)
  end

  @doc """
  ServerHousingResidences payload -> `[%{id, property_info_id, residence_info_id,
  wallpaper, entryway, roof, door, sky, music, ground, flags, unlocks}]`, in the
  client's field order (`0x14009ccc0`); `unlocks` are the set bits of the 64-byte
  unlock block (the HousingWallpaperInfo unlockIndexes the client lists at cost 0).
  """
  def residences(data) do
    r = PacketReader.new(data)
    {r, count} = bits(r, 32)

    {_r, list} =
      Enum.reduce(1..count//1, {r, []}, fn _, {r, acc} ->
        {r, _realm} = bits(r, 14)
        {r, id} = bits(r, 64)
        r = Enum.reduce(1..3, r, fn _, r -> elem(bits(r, 64), 0) end)
        {r, _type} = bits(r, 14)
        {r, _tile} = bits(r, 32)
        {:ok, _name, r} = PacketReader.read_wide_string(r)

        {r, values} =
          Enum.reduce(1..12, {r, []}, fn _, {r, vs} ->
            {r, v} = bits(r, 32)
            {r, [v | vs]}
          end)

        [property, info, wallpaper, entryway, roof, door, sky, music, ground, flags, _h, _g] =
          Enum.reverse(values)

        # 64 bytes of remodel unlock bits (bit i: byte i >>> 3, bit i &&& 7), then Deleted.
        {r, unlocks} =
          Enum.reduce(0..7, {r, []}, fn k, {r, acc} ->
            {r, v} = bits(r, 64)
            {r, acc ++ for(i <- 0..63, Bitwise.band(Bitwise.bsr(v, i), 1) == 1, do: k * 64 + i)}
          end)

        {r, _deleted} = bits(r, 1)

        {r,
         [
           %{
             id: id,
             property_info_id: property,
             residence_info_id: info,
             wallpaper: wallpaper,
             entryway: entryway,
             roof: roof,
             door: door,
             sky: sky,
             music: music,
             ground: ground,
             flags: flags,
             unlocks: unlocks
           }
           | acc
         ]}
      end)

    Enum.reverse(list)
  end

  @doc "ServerHousingBuildState payload -> `%{plot_index, stage, state}`."
  def build_state(data) do
    r = PacketReader.new(data)
    {r, _realm} = bits(r, 14)
    {r, _id} = bits(r, 64)
    {r, index} = bits(r, 32)
    {r, stage} = bits(r, 32)
    {_r, state} = bits(r, 3)
    %{plot_index: index, stage: stage, state: state}
  end

  @doc """
  The client's own plot-state gate: the loading screen waits while plot 0 has no
  plug and while any plot's state is outside {0, 4, 5} (the client's internal
  state after it handled the plot's message: a plug under way is 3).
  """
  def loadable?(plots) do
    plot0 = Enum.find(plots, &(&1.index == 0))
    plot0 != nil and plot0.plug > 0 and Enum.all?(plots, &(&1.state in [0, 4, 5]))
  end

  defp bits(r, n) do
    {:ok, v, r} = PacketReader.read_bits(r, n)
    {r, v}
  end
end
