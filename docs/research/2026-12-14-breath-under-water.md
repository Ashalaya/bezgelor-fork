# Breath under water

What the client and its data say about drowning, what the server does with it, and what is still
open. Issue: characters cannot drown, no breath meter under water.

## What the client fixes

* **The meter is a unit stat, not a Hazard row.** The Hazards add-on (`hazards.lua`) draws the
  breath bar from the interface event `BreathChanged(nBreath)` against a maximum of 100 and hides it
  at 100. The event is raised by the client's setter for the unit's breath field
  (WildStar64.exe 0x140466490). That setter sits at vtable slot 0x68 of the unit class, and the
  handler of ServerEntityStatUpdateFloat (0x0935; stat setter 0x1403d9a60) calls slot 0x68 for stat
  19 (NexusForever's `Unknown19`, float). So the server sends `ServerEntityStatUpdateFloat` with
  stat 19. `HazardType_Breath` (0) in ServerHazardList is a hazard table row type and is not what
  the player's breath bar uses; the `Hazard` rows of type 0 are quest and encounter meters.
* **Damage when empty** is a `ServerPlayerHealthUpdate` with the Suffocate mask bit (0x200). The
  client's handler (0x1403da0b0) raises `Breath_FlashEvent` for it and logs the damage as type 7
  (Drowning, `DamageType.Suffocate` in NexusForever).
* **The decay** is the unit property BreathDecay (UnitProperty2 125, default 0.8). Twenty
  UnitPropertyModifier effects (type 11) change it: the "Permanent Breath" and water-breathing spells
  add -0.8 or -10 (no drain), the Explorer's Enduring Breath multiplies it by 0.7, 0.55 and 0.4, a
  test spell adds 0.8.
* **Swimming** is the movement mode ModeType 1 (Swim), sent by the client as SetMode in
  ClientEntityCommand (NexusForever `MovementManager` applies it). The spell prerequisites
  `Caster_MustBe_Swimming` show the client keeps the state.

## What is not known

* The unit of BreathDecay (per second, per tick) and the refill and damage rates. They are designed
  values (docs/design/designed-values.md, "Breath under water").
* Where the water is. The terrain files hold ground heights only; the area files carry a water
  chunk (`Watg` in NexusForever's reader, which reads nothing from it) that has not been decoded.
  Until it is, a swimmer at the surface and a diver are treated alike.
* Whether the client sends SetMode as a single command or as keyframes (SetModeKeys) when it enters
  water. Only the single command is read.
* Behaviour in a live client: not observed.
