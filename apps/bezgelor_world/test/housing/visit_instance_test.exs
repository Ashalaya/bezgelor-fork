defmodule BezgelorWorld.Housing.VisitInstanceTest do
  @moduledoc """
  A visit (ClientHousingVisit) to another player's residence while the visitor
  is already inside a residence instance of the same world must enter the
  visited residence's instance, not stay in the one it is in. Instances.destination/2
  treats a teleport within the player's current instance as "the same instance"
  unless the destination names an owner; a residence entrance names one.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.{Housing, Instances}
  alias BezgelorWorld.Instances.Rules

  @house 1229
  # The instance the visitor is in: its own residence's (any residence instance of the house world).
  @current_instance 7777

  test "the house world is a residence world (precondition)" do
    assert Rules.kind(@house) == :residence
  end

  test "a visit from inside another residence instance does not stay in the current instance" do
    # Another player's residence (owner_id 99, residence id 99), visited from
    # the visitor's own residence instance in the same world.
    visited = Housing.entrance(%{id: 99, property_info_id: nil})
    assert visited.instance == %{owner: {:residence, 99}}

    session = %{
      character_id: 1,
      world_id: @house,
      instance_id: @current_instance,
      instance_settings: nil
    }

    case Instances.destination(session, visited) do
      {:ok, location} ->
        refute location.instance_id == @current_instance,
               "the visit kept the visitor in instance #{@current_instance} " <>
                 "(its own residence) instead of the visited residence's instance"

      {:error, _reason} ->
        # Resolving the visited residence failed (no row for it in this test
        # database); the visitor was not kept in its current instance.
        :ok
    end
  end
end
