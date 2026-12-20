defmodule BezgelorWorld.LiveEvents.MallDeathTest do
  @moduledoc """
  A player who dies in the SuperMall (world 3094, an expedition-kind map). The death dialog offers
  what an instance offers: the Holo-Crypt and Exit Instance, never Wake Here (the first live bot run
  asked for Wake Here, was refused with `:not_offered` and took that for an empty dialog). The
  Holo-Crypt wakes the player at the Grand Entrance, the instance document's start, in the same world,
  so the run goes on for the player; the document names no Holo-Crypt station of its own.
  """
  use ExUnit.Case, async: false

  import Bitwise

  alias BezgelorWorld.{Death, HoloCrypt}

  @mall 3094
  @showroom {322.3, -862.4, 266.8}
  @grand_entrance {594.6, -896.3, 81.2}

  # The test build lets Wake Here work everywhere (`config/test.exs` `death_overrides`); a server
  # does not, and the mall is checked as a server has it.
  setup do
    overrides = Application.get_env(:bezgelor_world, :death_overrides, %{})

    Application.put_env(
      :bezgelor_world,
      :death_overrides,
      Map.delete(overrides, :wake_here_everywhere)
    )

    on_exit(fn -> Application.put_env(:bezgelor_world, :death_overrides, overrides) end)
    :ok
  end

  test "the mall is an instance for death: Holo-Crypt and Exit Instance, no Wake Here" do
    assert Death.place(@mall) == :instance

    options = Death.options(Death.place(@mall), 0, false)

    assert (options &&& Death.flag(:holocrypt)) != 0, "the Holo-Crypt is offered"
    assert (options &&& Death.flag(:exit_instance)) != 0, "Exit Instance is offered"
    assert (options &&& Death.flag(:wake_here)) == 0, "Wake Here is not offered in an instance"
    assert options == 0x22
  end

  test "a Holo-Crypt wake from the showroom is at the Grand Entrance, in the mall" do
    ctx = %{world_id: @mall, position: @showroom}

    assert {:ok, location, _label} = HoloCrypt.instance(ctx, fn _objective -> false end)
    assert location.world_id == @mall
    assert location.position == @grand_entrance
  end

  test "Wake Here is refused in the mall, with the reason the bot saw" do
    death = %{
      options: Death.options(:instance, 0, false),
      countdown_until: 0,
      caster_request: nil
    }

    player = %{cooldown_left_ms: 0, credits: 1_000_000, cost: 0, group_in_combat?: false}

    assert {:error, :not_offered} = Death.check(:wake_here, death, 1_000, player)
  end
end
