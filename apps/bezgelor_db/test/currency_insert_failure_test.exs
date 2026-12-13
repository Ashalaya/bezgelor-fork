defmodule BezgelorDb.CurrencyInsertFailureTest do
  @moduledoc """
  A character's currency row that cannot be made. Loot credits are added from the zone process
  (`BezgelorDb.Inventory.add_currency_behind/3`), so a raise there stops the zone for everyone in
  it. The gain is queued on the character's writer instead: written once when the database takes
  it, or dropped with an error in the log.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorDb.{Inventory, Repo, WriteBehind}

  @moduletag :database
  @moduletag :no_client_data

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    previous = Application.get_env(:bezgelor_db, :write_behind)
    on_exit(fn -> restore(previous) end)
    :ok
  end

  defp restore(nil), do: Application.delete_env(:bezgelor_db, :write_behind)
  defp restore(settings), do: Application.put_env(:bezgelor_db, :write_behind, settings)

  defp retries(attempts) do
    Application.put_env(:bezgelor_db, :write_behind,
      base_backoff_ms: 20,
      max_backoff_ms: 20,
      max_attempts: attempts
    )
  end

  defp character do
    {_account, character} = BezgelorDb.DataCase.account_with_character()
    character
  end

  # Rolled back with the test's transaction.
  defp refuse_currency_rows,
    do: Repo.query!("ALTER TABLE character_currencies ADD CONSTRAINT test_refuse CHECK (false) NOT VALID")

  defp take_currency_rows, do: Repo.query!("ALTER TABLE character_currencies DROP CONSTRAINT test_refuse")

  test "a gain the database refuses for now is queued and written exactly once" do
    retries(500)
    c = character()
    refuse_currency_rows()

    log =
      capture_log(fn ->
        assert {:queued, _reason} = Inventory.add_currency_behind(c.id, :gold, 25)
        Process.sleep(60)
        take_currency_rows()
        :ok = WriteBehind.flush(c.id)
      end)

    assert log =~ "gold +25"
    assert Inventory.get_currency(c.id, :gold) == 25
    assert WriteBehind.pending(c.id) == 0
  end

  test "a gain for a character with no database row is dropped and logged, not raised" do
    retries(2)
    cid = 2_000_000_000

    log =
      capture_log(fn ->
        assert {:queued, _reason} = Inventory.add_currency_behind(cid, :gold, 5)
        :ok = WriteBehind.flush(cid)
      end)

    assert log =~ "gold +5 for character #{cid} dropped"
  end

  test "modify_currency answers an error when the row cannot be made" do
    assert {:error, %Ecto.Changeset{}} = Inventory.modify_currency(2_000_000_001, :gold, 5)
  end

  test "a row made first by another process is used" do
    c = character()

    Repo.query!("""
    CREATE FUNCTION test_made_first() RETURNS trigger AS $$
    BEGIN
      IF pg_trigger_depth() = 1 THEN
        INSERT INTO character_currencies (character_id, gold, inserted_at, updated_at)
        VALUES (NEW.character_id, 7, now(), now());
      END IF;
      RETURN NEW;
    END $$ LANGUAGE plpgsql
    """)

    Repo.query!(
      "CREATE TRIGGER test_made_first BEFORE INSERT ON character_currencies " <>
        "FOR EACH ROW EXECUTE FUNCTION test_made_first()"
    )

    assert %{gold: 7} = Inventory.get_or_create_currency(c.id)
  end
end
