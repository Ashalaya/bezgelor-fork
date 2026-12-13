defmodule BezgelorAuth.Sts.UnknownEmailTest do
  @moduledoc """
  The game login does not tell which emails have accounts. LoginStart answers an unknown email as
  it answers a known one: a salt that is the same at every try (an account's salt does not change)
  and a server key B that is new at every try. The refusal comes at KeyData, with the 3002 reply a
  wrong password gets, and counts like one (BezgelorAuth.LoginThrottle).
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorAuth.Test.StsClient
  alias BezgelorDb.Accounts

  @password "hunter22"

  setup do
    {ref, port} = StsClient.start_listener()
    on_exit(fn -> :ranch.stop_listener(ref) end)
    n = System.unique_integer([:positive])
    %{port: port, from: {127, rem(div(n, 250), 250) + 1, rem(n, 250) + 2, 78}}
  end

  defp unknown, do: "nobody#{System.unique_integer([:positive])}@nowhere.test"

  defp start(port, from, email) do
    c = StsClient.connect(port, from: from)
    StsClient.login_start(c, email)
  end

  test "LoginStart for an unknown email answers with a salt and a B, like a known one", %{
    port: port,
    from: from
  } do
    email = unknown()
    {_c, 200, salt, b} = start(port, from, email)

    known = "known#{System.unique_integer([:positive])}@test.local"
    {:ok, _} = Accounts.create_account(known, @password)
    {_c, 200, known_salt, known_b} = start(port, from, known)

    assert byte_size(salt) == byte_size(known_salt)
    assert_in_delta byte_size(b), byte_size(known_b), 2
  end

  test "the salt is the same at every try and differs between emails; B is new every time", %{
    port: port,
    from: from
  } do
    email = unknown()
    {_c, 200, salt1, b1} = start(port, from, email)
    {_c, 200, salt2, b2} = start(port, from, email)
    {_c, 200, salt3, _} = start(port, from, String.upcase(email))
    {_c, 200, other_salt, _} = start(port, from, unknown())

    assert salt1 == salt2
    assert salt1 == salt3
    assert salt1 != other_salt
    assert b1 != b2
  end

  test "KeyData is refused with 3002 and the login can start again", %{port: port, from: from} do
    email = unknown()
    c = StsClient.connect(port, from: from)
    {c, 401, body} = StsClient.srp_login(c, email, @password)
    assert body =~ ~s(code="3002")
    {_c, 200, _salt, _b} = StsClient.login_start(c, email)
  end

  test "refusals for an unknown email lock it out like an account", %{port: port, from: from} do
    email = unknown()

    for _ <- 1..5 do
      c = StsClient.connect(port, from: from)
      {c, 401, _} = StsClient.srp_login(c, email, @password)
      StsClient.close(c)
    end

    c = StsClient.connect(port, from: {127, 9, 9, 9})
    {_c, 401, body} = StsClient.login_start(c, email)
    assert body =~ ~s(code="3002")
  end
end
