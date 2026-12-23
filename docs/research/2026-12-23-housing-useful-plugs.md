# Three housing plugs with units of their own, and the Holo-Targets (#1020, #2557)

Three sold plugs drew their buildings and nothing else: the Vending Machine sold nothing, the Storage Unit opened
nothing and the Training Grounds had nothing to train on. The Holo-Target decor could be placed and not attacked.
This note records what each held in the original game, where that comes from and what the server does now. The
values chosen are also in `docs/design/designed-values.md` (Housing, and Combat: creatures).

## Where the units stood

Jabbithole's NPC pages for the housing zone ("Housing Skymap") carry the places its users' addon recorded, as
whole metres in the world. The 1x1 plots are 32 m squares whose centres are known (`Housing.Plugs.anchor/3`), so a
record minus its plot's centre is a place on the plug, to the metre. Every unit below falls on a prop of its plug's
cell that fits it, which the records could not do by chance.

| Plug | World | Unit (Creature2) | Recorded, from the plot's centre | What the cell draws there |
|---|---|---|---|---|
| Vending Machine (206) | 1780 | Snack-O-Matic 3000 (39021) | x 0 to 1, z 4 to 5 | The vending machine, at (0.2, 4.3) |
| Storage Unit (351) | 1975 | Private Storage (42328) | x -5 to -4, z -1 to 0 | The middle of the closed round vault, 13 m across |
| Storage Unit (351) | 1975 | Antsy Insecurity Turret (42351) | x 10 to 11, z 1 to 2 | A tripod gun, at (10.6, 1.8) |
| Training Grounds (91) | 1359 | Target Dummy (50715) | x -7 to -6, z 6 to 7 | The raised boards behind the sandbags, 0.81 m up |

Each plug draws the same world at its four facings.

The machine's and the vault's records are inside the props that draw them, and a client does not offer to use a unit
it cannot see from the camera. In a client the machine could be used only with the camera low, and the bank not at
all. So the two stand in front of what draws them: the machine's unit half a metre before its front, the bank's
beside the vault's door, next to the panels on its right.

Pages, all archived on 2014-06-26 (`web.archive.org/web/<time>/http://www.jabbithole.com/npcs/<page>`):
`20140626001122` `snack-o-matic-3000-60`, `20140626113939` `private-storage-60`, `20140626105242`
`antsy-insecurity-turret-60`, `20140626110828` `target-dummy-60`.

## The units

| Unit | What the client's tables say |
|---|---|
| Snack-O-Matic 3000 | CreationTypeEnum 0, Friendly To All (219), level 42. Its stock of 14 foods and medicines is already in `vendor_stock.json`, from its archived page |
| Private Storage | CreationTypeEnum 10, `activationFlags` 1 (a banker): using it opens the character's bank |
| Antsy Insecurity Turret | CreationTypeEnum 0, Friendly To All, level 50; its gossip set holds eight lines |
| Target Dummy | CreationTypeEnum 0, faction 1277 ("Neutral to Players, Friendly to NPCs"), levels 6 to 50, about 100 million health. The archived page gives 10,010,079 for June 2014 |

The displays of the first three (21555, 21526, 21529) are the invisible man: the cell draws the machine, the vault
and the gun. The bank's (21526) is twice the usual size, which put its icon above the vault's roof; it is sent as the
plain invisible man (21780), and the icon hangs at a person's height. The turret's unit stands 1 m up, so its name is
over the gun. The Target Dummy has a model of its own, the same as the Holo-Targets'.

## The Holo-Targets (#2557)

HousingDecorInfo 1778, 1779, 1781, 1782 and 1783 name Creature2 65803 to 65807 as their active prop. The server
sent every active prop as Friendly To All, and a player cannot attack a friendly unit. Of the 537 active props, 531
are Friendly To All in their own row, one names no faction, and the five Holo-Targets have faction 1277, as the
Holo-Targets captured in the capitals do. They are now sent with their own faction.

Two more things kept a placed one from being hit, or from looking right. Both held for all usable decor:

* **The unit stood somewhere else.** A decor's position is in the residence's own axes. The unit was placed at
  `{1472 + x, y, 1440 + z}`; the decor is drawn at `{1472 + z, y - 715, 1440 - x}`, a quarter turn round
  (`Housing.Rules.world_place/3`). The units of all 684 usable decor were some 715 m up in the air. Decor on the
  house's plot, which includes everything inside the house, is in the axes of the house's building, up to 10 m from
  the middle of the plot and in two houses not turned (`Housing.Rules.decor_axes/2`, read from the client and its
  maps; not yet looked at in a client).
* **Decor and unit are both drawn.** The client draws the decor's own model and its unit's over it. For 344 usable
  decor (people, animals, mannequins) the decor's own model is an invisible box, and the unit is what is seen. For
  most of the others the unit's model is another thing: every chair's is the same leaf chair, every lamp's the same
  candle. Those units are now sent invisible. For the Holo-Targets both have the same model, and only the unit's is
  the hologram, so there the decor is sent at a hundredth of its size, and the size the owner chose is kept.

While a Holo-Target is held from the crate, the client draws its own preview: the cloth dummy.

## What a dummy does

It takes hits, its attacker is in combat with it, and it does nothing back: no attack, no chase, no turning. When it
has not been hit for the server's threat timeout (10 s) it lets go and is at full health again, as any creature
that leaves a fight. It gives no loot and no experience, and a destroyed one stands again after 10 s. It is sent no
stance when the fight ends: the default stance of this model is the broken dummy, lying on the ground.

## Tested in a client

The machine's shop, the bank with its icon, the fight with both dummies and what is left of them after it, and a
Holo-Target stored, placed again and moved. Not looked at: the turret's lines and the machine's repair tab.

## Not known

* The level of the Target Dummy on a player's plot. Its row allows 6 to 50; the archived page lists one record. The
  server gives it the home owner's level.
* Whether the original dummy's health came back at once, and after how long.
* The height of the units: the records hold no height. The dummy stands on its boards; the others are at a height
  that shows their icon or name well.
* How the original game kept a Holo-Target's decor from being seen.
* The other plugs whose units are not placed yet, such as the Firework Launcher (159) and the Large Training
  Grounds (272).
