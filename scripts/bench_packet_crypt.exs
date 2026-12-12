# PacketCrypt: the 8-byte block cipher against the byte-at-a-time one it replaced.
#
#   cd apps/bezgelor_crypto && MIX_ENV=test mix run ../../scripts/bench_packet_crypt.exs
#
# (MIX_ENV=test because the old cipher lives in test/support as the equivalence test's
# reference.) Prints microseconds per call, best of five runs, for packet sizes from a
# movement update to a large zone-enter packet, in both directions. The two ciphers'
# output is compared on the way.
alias BezgelorCrypto.PacketCrypt
alias BezgelorCrypto.PacketCryptReference, as: Old

crypt = PacketCrypt.new(PacketCrypt.key_from_ticket(:crypto.strong_rand_bytes(16)))

best = fn fun, iterations ->
  fun.()

  1..5
  |> Enum.map(fn _ ->
    {us, _} = :timer.tc(fn -> for _ <- 1..iterations, do: fun.() end)
    us / iterations
  end)
  |> Enum.min()
end

IO.puts("size B   dir       old us/call   new us/call   speed-up")

for size <- [16, 64, 256, 1024, 4096, 16_384, 65_536], dir <- [:encrypt, :decrypt] do
  data = :crypto.strong_rand_bytes(size)
  iterations = max(div(200_000, size), 10)

  old = fn -> apply(Old, dir, [crypt, data]) end
  new = fn -> apply(PacketCrypt, dir, [crypt, data]) end
  if new.() != old.(), do: raise("outputs differ at #{size}")

  o = best.(old, iterations)
  n = best.(new, iterations)

  IO.puts(
    :io_lib.format("~6w   ~-8w ~12.2f  ~12.2f   ~7.1fx", [size, dir, o, n, o / n])
    |> IO.iodata_to_binary()
  )
end
