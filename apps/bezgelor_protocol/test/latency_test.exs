defmodule BezgelorProtocol.LatencyTest do
  @moduledoc """
  The round trips a connection records (issue #2498): a histogram of the client's reported RTTs,
  its exact p50 and p95, and the network prefix kept about the player's address.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.Latency

  defp hist(values), do: Enum.reduce(values, Latency.new(), &Latency.add(&2, &1))

  describe "the histogram" do
    test "counts each round trip, and keeps the total and the maximum" do
      latency = hist([30, 50, 50, 90])

      assert latency.n == 4
      assert latency.max == 90
      assert latency.hist == %{30 => 1, 50 => 2, 90 => 1}
    end

    test "the first sample starts the session" do
      assert Latency.new().started_at == nil

      latency = Latency.add(Latency.new(), 42)
      assert %DateTime{time_zone: "Etc/UTC"} = latency.started_at
    end

    test "0 ms (the client has not measured yet) is ignored" do
      latency = hist([0, 30, 0])

      assert latency.n == 1
      assert latency.hist == %{30 => 1}
      assert Latency.summary(latency) == %{samples: 1, p50: 30, p95: 30, max: 30}
      assert Latency.add(Latency.new(), 0) == Latency.new()
    end

    test "anything over a minute is not a round trip and is ignored" do
      assert hist([60_001]).n == 0
      assert hist([4_000_000]).n == 0
      assert hist([60_000]).n == 1
    end

    test "a histogram with no samples has no summary" do
      assert Latency.summary(Latency.new()) == nil
      assert Latency.percentile(Latency.new(), 0.5) == nil
      assert Latency.percentile(Latency.new(), 0.95) == nil
    end
  end

  describe "percentiles" do
    test "p50 and p95 of 1..100 are the nearest rank" do
      latency = hist(1..100)

      assert Latency.percentile(latency, 0.5) == 50
      assert Latency.percentile(latency, 0.95) == 95
      assert Latency.summary(latency) == %{samples: 100, p50: 50, p95: 95, max: 100}
    end

    test "a short session rounds up to the next sample" do
      latency = hist(1..7)

      assert Latency.percentile(latency, 0.5) == 4
      assert Latency.percentile(latency, 0.95) == 7
    end

    test "repeated values are counted, not listed" do
      # ranks 3 and 5 of five samples: 20, 20, 20, 80, 80
      latency = hist([20, 20, 20, 80, 80])

      assert Latency.percentile(latency, 0.5) == 20
      assert Latency.percentile(latency, 0.95) == 80
      assert Latency.summary(latency) == %{samples: 5, p50: 20, p95: 80, max: 80}
    end
  end

  describe "the address prefix" do
    test "an IPv4 address keeps its first three octets" do
      assert Latency.ip_prefix({192, 168, 4, 9}) == "192.168.4.0/24"
      assert Latency.ip_prefix({10, 20, 30, 40}) == "10.20.30.0/24"
    end

    test "an IPv6 address keeps its first 48 bits" do
      address = {0x2001, 0x0DB8, 0x1234, 0x5678, 0x9ABC, 0xDEF0, 0x1111, 0x2222}

      assert Latency.ip_prefix(address) == "2001:db8:1234::/48"
    end

    test "an IPv4-mapped IPv6 address is an IPv4 address" do
      assert Latency.ip_prefix({0, 0, 0, 0, 0, 0xFFFF, 0xC0A8, 0x0409}) == "192.168.4.0/24"
    end

    test "the whole address never appears in the prefix" do
      v4 = {203, 0, 113, 77}
      refute Latency.ip_prefix(v4) =~ "203.0.113.77"
      assert Latency.ip_prefix(v4) == "203.0.113.0/24"

      v6 = {0xFE80, 0x0000, 0x0000, 0x0000, 0x0202, 0xB3FF, 0xFE1E, 0x8329}
      refute Latency.ip_prefix(v6) =~ "fe80::202:b3ff:fe1e:8329"
      assert Latency.ip_prefix(v6) == "fe80:0:0::/48"

      mapped = {0, 0, 0, 0, 0, 0xFFFF, 0x0A14, 0x1E28}
      refute Latency.ip_prefix(mapped) =~ "10.20.30.40"
    end

    test "nothing else has a prefix" do
      assert Latency.ip_prefix(nil) == nil
      assert Latency.ip_prefix("192.168.4.9") == nil
      assert Latency.ip_prefix({192, 168, 4}) == nil
      assert Latency.ip_prefix({256, 1, 1, 1}) == nil
      assert Latency.ip_prefix({1, 2, 3, 4, 5}) == nil
      assert Latency.ip_prefix({0x1_0000, 0, 0, 0, 0, 0, 0, 0}) == nil
    end
  end
end
