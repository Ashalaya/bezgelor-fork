defmodule BezgelorDb.HandoffAccountConflictTest do
  @moduledoc """
  Review 2, P4: on a test world an account registered there must never become a live player's
  account at the crossing (the registrant's password would still open it). Registration is closed
  on a disposable test world, and a crossing refuses to adopt a local account that was not made
  by an earlier crossing.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.Accounts
  alias BezgelorDb.Repo

  setup do
    saved = Application.fetch_env(:bezgelor_world, :instance)

    on_exit(fn ->
      case saved do
        {:ok, v} -> Application.put_env(:bezgelor_world, :instance, v)
        :error -> Application.delete_env(:bezgelor_world, :instance)
      end
    end)
  end

  test "a crossing does not adopt a locally registered account with live's id" do
    {:ok, local} = Accounts.register_account("registrant@example.com", "Passw0rd-12")

    assert {:error, :local_account_conflict} =
             Accounts.upsert_handoff_account(%{
               id: local.id,
               email: "liveplayer@example.com",
               email_verified: true
             })

    kept = Repo.reload!(local)
    assert kept.email == local.email
    assert kept.salt == local.salt
    assert kept.verifier == local.verifier
  end

  test "an account made by an earlier crossing is still updated at the next one" do
    id = 900_000 + rem(System.unique_integer([:positive]), 99_999)
    attrs = %{id: id, email: "crosser#{id}@example.com", email_verified: false}
    assert {:ok, _} = Accounts.upsert_handoff_account(attrs)
    assert {:ok, again} = Accounts.upsert_handoff_account(%{attrs | email_verified: true})
    assert again.email_verified_at
  end

  test "a test world's copy of a live account is offered no password reset" do
    id = 900_000 + rem(System.unique_integer([:positive]), 99_999)

    {:ok, copy} =
      Accounts.upsert_handoff_account(%{id: id, email: "copy#{id}@example.com", email_verified: true})

    assert {:error, :account_closed} = Accounts.password_reset_eligibility(Accounts.get_by_id(copy.id))
  end

  test "registration is closed on a disposable test world, open elsewhere" do
    Application.put_env(:bezgelor_world, :instance, name: "arboria", disposable: true)

    assert {:error, :registration_closed} =
             Accounts.register_account("someone@example.com", "Passw0rd-12")

    Application.put_env(:bezgelor_world, :instance, name: "production")
    assert {:ok, _} = Accounts.register_account("someone@example.com", "Passw0rd-12")
  end
end
