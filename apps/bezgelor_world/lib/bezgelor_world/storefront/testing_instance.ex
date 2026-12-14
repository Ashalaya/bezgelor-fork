defmodule BezgelorWorld.Storefront.TestingInstance do
  @moduledoc """
  Is this node a testing or development one, not production? The tester tool `/c store coins`
  (`Storefront.Commands`) answers only on such a node.

  Production is the instance label `production` (`BezgelorCore.Realm.label/0`), or no label in a
  release build (a release without `INSTANCE_NAME` is production, docs/design/instances.md). A
  development or test node without a label is a testing one.
  """

  alias BezgelorCore.Realm

  @doc """
  May this instance run the testing-only tools? Not production: the label `production`, or no
  label in a release build.
  """
  @spec allowed_instance?(atom(), String.t() | nil) :: boolean()
  def allowed_instance?(_env, "production"), do: false
  def allowed_instance?(:prod, nil), do: false
  def allowed_instance?(_env, _label), do: true

  @doc "May this node run the testing-only tools (`allowed_instance?/2` for this node)?"
  @spec testing_instance?() :: boolean()
  def testing_instance?,
    do: allowed_instance?(Application.get_env(:bezgelor_world, :config_env, :prod), Realm.label())
end
