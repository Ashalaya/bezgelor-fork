defmodule BezgelorProtocol.RateLimitRuntimeConfigTest do
  @moduledoc """
  RATE_LIMIT_MODE: the message-rate limits (BezgelorProtocol.RateLimit) drop what is over a limit
  in production unless it says `log` or `off`. Development and tests keep `log` (config/dev.exs,
  config/test.exs) unless it is set; the movement check is not changed by it.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  @runtime Path.expand("../../../../config/runtime.exs", __DIR__)

  # What a production release cannot start without (as BezgelorPortal.RuntimeConfigTest).
  @prod_env %{
    "DATABASE_URL" => "ecto://u:p@127.0.0.1:5432/bezgelor",
    "SECRET_KEY_BASE" => String.duplicate("s", 64),
    "CLOAK_KEY" => Base.encode64(:binary.copy(<<1>>, 32)),
    "PHX_HOST" => "bezgelor.example",
    "WORLD_PUBLIC_ADDRESS" => "203.0.113.7",
    "RESEND_API_KEY" => "re_test"
  }

  setup do
    names = ["RATE_LIMIT_MODE" | Map.keys(@prod_env)]
    saved = Map.new(names, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(saved, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)

    System.delete_env("RATE_LIMIT_MODE")
    :ok
  end

  defp trust_checks(env, mode) do
    if env == :prod, do: Enum.each(@prod_env, fn {k, v} -> System.put_env(k, v) end)

    if mode,
      do: System.put_env("RATE_LIMIT_MODE", mode),
      else: System.delete_env("RATE_LIMIT_MODE")

    @runtime
    |> Config.Reader.read!(env: env, target: :host)
    |> get_in([:bezgelor_protocol, :trust_checks])
  end

  test "production rejects by default and leaves the movement check alone" do
    checks = trust_checks(:prod, nil)
    assert checks[:rate_limit][:mode] == :reject
    assert checks[:movement] == nil
  end

  test "production can log or switch the limits off" do
    assert trust_checks(:prod, "log")[:rate_limit][:mode] == :log
    assert trust_checks(:prod, "off")[:rate_limit][:mode] == :off
    assert trust_checks(:prod, " Reject ")[:rate_limit][:mode] == :reject
  end

  test "anything else stops the start" do
    assert_raise RuntimeError, ~r/RATE_LIMIT_MODE is not reject, log or off/, fn ->
      trust_checks(:prod, "drop")
    end
  end

  test "development is left to config/dev.exs unless set" do
    assert trust_checks(:dev, nil) == nil
    assert trust_checks(:dev, "reject")[:rate_limit][:mode] == :reject
  end

  test "tests are never changed" do
    assert trust_checks(:test, "reject") == nil
  end
end
