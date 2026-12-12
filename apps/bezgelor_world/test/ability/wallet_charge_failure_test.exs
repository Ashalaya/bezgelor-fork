defmodule BezgelorWorld.Ability.WalletChargeFailureTest do
  @moduledoc """
  An AMP respec or commit takes its credits from the zone process (`Zone.SpecHooks`, through
  `Ability.Wallet.charge/2` and `Vendor.apply_currency/3`). When the database refuses the write, the
  hard match `{:ok, currency} = Db.modify_currency(...)` raised and stopped the zone for everyone in
  it. The charge now answers `{:error, :unavailable}`, nothing is taken, and the respec is refused.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, Repo}
  alias BezgelorWorld.Ability.Wallet

  setup do
    previous = Application.get_env(:bezgelor_world, :ability_store)
    Application.put_env(:bezgelor_world, :ability_store, :db)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_world, :ability_store, previous),
        else: Application.delete_env(:bezgelor_world, :ability_store)
    end)

    {_account, character} = account_with_character()
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 500)
    {:ok, character: character}
  end

  test "a charge takes the credits when the database takes the write", %{character: c} do
    assert {:ok, [_ | _]} = Wallet.charge(c.id, 200)
    assert Inventory.get_currency(c.id, :gold) == 300
  end

  test "a charge the database refuses is an error, not a raise, and nothing is taken", %{
    character: c
  } do
    Repo.query!(
      "ALTER TABLE character_currencies ADD CONSTRAINT test_refuse CHECK (false) NOT VALID"
    )

    assert {:error, :unavailable} = Wallet.charge(c.id, 200)

    Repo.query!("ALTER TABLE character_currencies DROP CONSTRAINT test_refuse")
    assert Inventory.get_currency(c.id, :gold) == 500
  end

  test "a charge above the balance is still insufficient", %{character: c} do
    assert {:error, :insufficient} = Wallet.charge(c.id, 501)
  end
end
