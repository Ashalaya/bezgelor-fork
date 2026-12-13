# Our message layouts against The Genesis Prime's schema (2026-12-05)

[The Genesis Prime](https://github.com/jamespdaily/the-genesis-prime), a WildStar server written by Jim Daily,
keeps its message layouts in one machine-readable schema: 171 messages, each field with its width and the client
function it was read from. We compared every layout our server reads or writes with that schema, and settled each
difference with the real client rather than with either side's claim. This page records what was compared, what
was found and what is still open. The comparison was against our `main` at `5419ccd1` and The Genesis Prime at
`a7d85b82`.

## Method

1. Each schema message was flattened to a list of field widths, and each of our packet modules (writer or reader)
   to the same form, by script. The two lists were compared by machine and every difference was then read by hand.
2. Every server-to-client layout in the schema was encoded with sample values, one payload per variant of each
   union, and run through the client's own unpack function with our client oracle
   ([the oracle](../community/oracle/README.md), `oracle.py --batch`). A layout passes when the client returns
   success and reads every bit sent and no more. One payload with a deliberately wrong width was included to show
   that the check can fail; it was rejected.
3. Where a difference was about meaning rather than width, the client function was disassembled.

## Results

| Measure | Count |
|---|---|
| Messages in the schema | 171 (101 server to client, 1 both ways, 69 client to server); 165 distinct ids |
| Ids our opcode table names | 162 of 165. Not named: `0x0002` (a bare network message that is not in the client's message table), `0x00CA` and `0x00FC` (both named by a pending change to the opcode table) |
| Server-to-client ids we write | 88 of 96. Field by field, 88 agree in width and order; one record places fields wrongly (below) |
| Client-to-server messages we handle | 63 of 69. Of those, 48 were compared by layout and all agree; 10 have no body; 5 handlers ignore the body |
| Schema payloads run through the client | 365, over 95 ids. The client accepted all of them and read every bit |

**One error on our side.** The shared item record (`NetworkItem`, used by `ServerItemAdd`, `ServerPlayerCreate`,
inspect and guild bank lists) wrote the five fields after the durability float in the wrong order. Their widths
match, so the oracle accepted the packet, but the client stored the item flags byte as zero and read our bound flag
as a remaining duration of one millisecond. An item bound before a relog therefore arrived unbound. The order was
established from the client's struct (marker values at each offset) and from the function that copies the record
into the item. The fix is a separate change with its own test.

**No layout errors on The Genesis Prime's side.** The client's parser accepted every server-to-client layout in
the schema as written. In a few places the schema is narrower than what the client accepts (an optional block
fixed to one tag, a count fixed at zero, a value type fixed at one); our broader forms are accepted as well, so
these are not errors.

## Follow-up work this audit started

| Topic | Where it stands |
|---|---|
| Our reader of the client's movement message (`0x0637`) stopped at nine command kinds it did not know, and dropped every command after them | Every kind the client reads is now stepped over at the width the client's own `0x0637` reader confirms (separate change) |
| `0x07FB`: some targets of a cast were missed | Sent for the targets that deflected every effect of a cast (separate change) |
| `0x036A`: the server ends the connection, with a reason | Sent before an administrator's kick or a flood disconnect (separate change) |
| The two price multipliers in `0x090B` (vendor window) | We wrote the sell multiplier first; the client multiplies buy prices by the first and sell values by the second, as The Genesis Prime has them. With every vendor at sell 0.25 and buy 1.0, the window would list items for sale at a quarter of what we charge (read from the client code, to be seen in game). Swapped (separate change) |
| `0x00CA`: an item's charges changed | Not sent: when using an item spends a charge we already send the whole item again, which carries the new count. The client's `0x00CA` handler only stores the count on the item it finds and raises no event of its own, so it would add nothing |

## Open items

1. **Names of the seven damage amounts.** The widths agree; the names from the second value on do not. In the
   client's combat-log handler (`0x140563dc0`), a multi-hit record's seven amounts go to the add-on's damage table as
   raw damage, damage amount, (third value unused there), absorption, shield, glance and a seventh field, which is The
   Genesis Prime's order; we name them raw, scaled raw, absorbed, shield, adjusted, overkill and glance. Whether the
   effect result in `ServerSpellGo` reaches the same record still needs the unpack that fills it, so nothing is
   changed yet.
2. **What `0x015C` is.** Both servers read 3 bits. We treat it as breaking a knockdown and `0x00DE` as the dash; The
   Genesis Prime calls `0x015C` a dash. The client sends `0x015C` (`0x14039f8cd`) after a check that can refuse with
   result `0x13D` (`0x1403ae8c0`), and keeps the 3-bit value with the time it was sent; what sets that value is not
   read yet.
3. **Handlers that ignore a useful body.** `0x00F2` carries the WorldZone the player stands in (15 bits) and
   `0x00FB` a float.
4. **Messages The Genesis Prime implements that we do not send:** the quest periodic reset (`0x0362`), quest retry
   and ignore (`0x0365`, `0x035E`), character rename (`0x0786`, `0x014B`), the spell threshold message `0x0815`, the
   client's `0x00FC` (one bit and a position) and the level-up replay request (`0x07A5`).

## Credit

The schema, and the client functions it cites, are Jim Daily's work on The Genesis Prime. Nothing of its code or
data is copied here; every layout we depend on was checked against our own copy of the client.
