defmodule BezgelorWorld.Scripts.BodyInTheSnowTest do
  @moduledoc """
  The Buried Survivor of "Body in the Snow" (`BezgelorWorld.Scripts.BodyInTheSnow`): his walk starts at
  the body, goes down the slope, and he goes after its last point.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorWorld.Scripts.BodyInTheSnow

  # The Body in the Snow (Creature2 12545), spawn 269 of world 426.
  @body {3993.333, -653.9386, -5673.976}

  test "the walk starts within a metre of the body and goes down the slope" do
    [{x, y, z} | _] = path = BodyInTheSnow.path()
    {bx, by, bz} = @body
    assert :math.sqrt((x - bx) ** 2 + (y - by) ** 2 + (z - bz) ** 2) < 1.0

    heights = Enum.map(path, &elem(&1, 1))
    assert heights == Enum.sort(heights, :desc)
  end

  test "after the last leg he waits, then goes; before it he walks on" do
    last = length(BodyInTheSnow.path()) - 1
    tag = {:buried_survivor, 1}

    assert [{:timer, {:gone, ^tag}, _ms}] = BodyInTheSnow.on_timer({:leg, tag, last}, nil, nil)
    assert [{:despawn, {:spawned, ^tag}}] = BodyInTheSnow.on_timer({:gone, tag}, nil, nil)

    assert [{:move_to, {:spawned, ^tag}, to, _speed}, {:timer, {:leg, ^tag, 2}, _}] =
             BodyInTheSnow.on_timer({:leg, tag, 1}, nil, nil)

    assert to == Enum.at(BodyInTheSnow.path(), 2)
  end

  test "other quests and states do nothing" do
    assert BodyInTheSnow.on_quest_state_change(%{guid: 1}, 3689, 1, nil, nil) == :ok
    assert BodyInTheSnow.on_quest_state_change(%{guid: 1}, 3712, 3, 1, nil) == :ok
  end
end
