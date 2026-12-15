# Supplyline (WoW Forever)

Formerly *Reagent Atlas*. Commands: `/sl` or `/supplyline` (the old `/ra` still works).

## What's new

See `CHANGELOG.md` for every change, newest first.

## Folder layout

```
Supplyline/
  Supplyline.toc        addon info and load order
  Bindings.xml          key bindings (must stay in this folder)
  README.md             this file
  CHANGELOG.md          what changed in each version
  LICENSE.txt           Supplyline's licence
  Licenses/             licences for the data sources
  Core/                 shared helpers, colours, fonts, settings, slash commands
  Data/                 generated tables: items, mobs, nodes, recipes, zones, fish
  Logic/                where things come from, prices, routes, learning
  UI/                   windows, map pins, zone maps, tracker, tooltips
  Media/
    Brand/              addon icon, minimap icon, home banner, watermark
    Markers/            map pin teardrop, rings, symbols, key icons, check, respawn ring
    UI/                 buttons, pills, shadows, glows and small interface icons
```

Images are 32-bit TGA, white on transparent where the game tints them. Marker images come in sets:
`Ring_<kind>`, `Sym_<kind>` and `Key_<kind>` (ring and symbol together), where kind is nodes, mine, herb, mobs,
skin, vend or fish.

## What it covers

536 reagents used by 2,327 obtainable Forever recipes (Alchemy, Blacksmithing, Cooking, Enchanting, Engineering,
First Aid, Leatherworking, Mining/smelting, Tailoring), including Forever's new materials (Frilled Lichen, Rosecap,
Stranglevine, Pyrite, Bauxite, Pitchblende, Heavy Thorium Ore, Marefoil, Demonsage, Fel Crystal, Whimsyfin...).

For each reagent:

| Source | What you see |
|---|---|
| Gather | herb / ore nodes, the skill each node needs (green if you have it, red if not), every zone, map pins |
| Dropped by | the best mobs to farm (drop chance weighted by how many spawn), level range, elite / rare / boss, zone, pins |
| Skinning | mobs to skin, chance, and the Skinning skill the mob's level needs |
| Sold by | vendors, zone, faction (red if hostile to you), limited stock and restock time, reputation discount faction |
| Fishing | zones, catch chance, minimum Fishing skill and the no-getaway skill, winter/summer-only fish |
| Made by | the recipe or smelt that makes it, with its own reagents (click through) |
| Found in | clams, crates and lockboxes that contain it |
| Disenchanting | which items to disenchant (by required level) |

## Zone map in the browser

The browser window has its own zone map on the right (toggle it with **Hide map / Show map**).

- Opening a reagent, pattern or recipe draws every known source on the map in its colour: drops, skinning, gathering
  nodes, vendors and trainers. It opens on your current zone if a source is there, otherwise the zone with the most spots.
  Use **<** and **>** to step through the other zones.
- Click a source line (for example a mob under *Drops from*, with its drop chance) to highlight just that mob's spawn points.
  Hover a dot for the name, drop chance and coordinates; click a dot for a waypoint to that exact spot.
- Sources inside dungeons and raids say which instance (and boss) they are in, since they have no outdoor positions.
- Right-click a source line for a waypoint to its nearest spot. **Open world map** opens the full map on the same zone.

## Farming routes (ore, herbs, fishing pools)

Open a gathered reagent (for example Copper Ore) and the **Farming route** section ranks the zones by how little you
travel per node: node count, loop length, yards between nodes and a lap-time estimate. Click a zone to start, or use
**Farm route** under the browser map, or `/sl route copper ore`.

- The loop runs through every known node you can gather in that zone (nodes above your skill and far-off single nodes
  are left out by default), built as a shortest-path loop.
- **Route window**: a small, movable, see-through map with the loop, the node dots, you (arrow) and the next node
  (white), plus a direction arrow and distance. The gear button sets: whole zone or "around me" view, opacity, size,
  map art, lock, minimap dots, world map line, auto waypoint, skill filter, skip/reverse/restart/stop.
- **Minimap**: the route drawn as lines between the nodes, a white line from you to the next node, and node dots (the next
  node is held on the minimap edge so it points the way). Each can be turned off in the gear menu.
- **World map**: the loop drawn as a line. **Waypoint**: moves to the next node as you reach each one (TomTom if installed).
- Every route starts where you are: in your current zone when the reagent is there, with the first target the
  closest node to you and the loop running away from your side. Start it from another zone and it re-anchors to
  your position as you arrive. A white line runs from you to the next node in the route window and on the minimap.
- The target moves on automatically when you get within 30 yards of a node.
- Routes are straight lines between nodes: they don't know about water, cliffs or walls.

### More route features (1.8)

- **Both professions on one loop**: with Mining and Herbalism, the route also runs through the herbs (or ore) you can
  gather in that zone. Ore dots are orange, herbs green. Right-click the ranking line in the browser to turn it off.
- **Skips nodes you just gathered**: nodes you reach fade out and the target jumps to the next node that is likely up
  (respawn time 3-20 minutes, default 5). If everything was just gathered it waits at the one that respawns first.
- **Learns from you**: spots where you've looted the item, and your GatherMate2 / ForeverGather saves, are added to the
  route. Spots you've reached 5+ times without ever finding a node are dropped.
- **Prices stay current**: opening the auction house quietly refreshes the prices of your route, shopping list and
  recently farmed items; anything you or another addon (TSM, Auctionator) searches there is picked up too, and a price
  you saw in the last 30 minutes wins over saved data. TSM data refreshes whenever the TSM app syncs and you log in or
  reload. Everything is re-read every two minutes.
- **Gold per hour**: session time, items gathered (including stones and gems from the nodes), their worth and gold per
  hour in the route window. Prices come from TradeSkillMaster (DBMarket), Auctionator, Auctioneer, Naowh Forever's
  auction prices or your own scans (a **Scan reagent prices** button at the auction house), whichever is loaded; pick
  one under Prices from. Zone rankings show estimated gold per hour, replaced by your real rate once you've farmed a
  zone for 10 minutes.
- **Shopping-list goals**: route items on your shopping list show progress (e.g. 23/40); you get a message and a sound
  when it's done, and the route can stop itself.
- **Skill-up ranking**: rank zones by orange and yellow nodes instead of travel or gold.
- **Zone warnings**: each zone shows its mob levels (red if above you) and whether it's mostly the other faction's
  territory; dangerous zones sort last.
- Find Minerals / Find Herbs is turned on when a route starts. **Ctrl+Alt-click** an ore or herb in your bags to start
  its best route; Shift-click Supplyline in the addon menu to show the route window.

## Learning recipes (patterns, plans, formulas, schematics, recipes)

Open a recipe in the **Recipes** view to see **How to learn** it:

- **Trainer**: training cost, the trainer rank needed (Apprentice/Journeyman/Expert/Artisan) and the nearest trainers
  for your faction.
- **Recipe item** (pattern, plan, formula, schematic, recipe): the reputation it needs (green if you have it), its price,
  and every source - mobs that drop it with drop chance and level, vendors with limited stock and restock time,
  quest rewards with the quest giver, and containers. World-drop recipes are flagged, with the best known rates listed.
- **Show pins** puts the drop mobs, vendors, quest givers and trainers on your map. Click a line for a waypoint.
- Hovering a recipe item anywhere shows what it teaches, the reputation needed and its best source.
- **Merchant's Favor** recipes (Forever's trade-reputation vendors) show their Favor cost and the Durotar Supply and
  Logistics / Azeroth Commerce Authority standing they need, coloured against your own standing, with where to earn it.
- Camping Blueprints (Herbalism, Skinning and Fishing lines included) show the dungeon boss that drops them.

1,866 recipe items are covered (1,093 drop, 806 sold, 118 quest rewards, 184 reputation-gated, 178 with Merchant's Favor costs).

## How to use

- `/sl` opens the browser. Modes: **Reagents**, **Recipes**, **Zones** ("what can I farm here?") and **Shopping list**.
- Filter by profession with the coloured buttons; search by name (Recipes also search by reagent).
- Click a source line for a waypoint to its nearest spot (TomTom if installed, otherwise the game's map pin);
  right-click to open the world map there.
- **Track** a reagent with a target amount, or pick a recipe, set the number of crafts and **Add to list**.
  The shopping list panel counts bags + bank and tells you when each item is done.
- World map pins show your shopping list and the reagent you are viewing. The coloured buttons at the top-right of
  the map toggle each pin type; the herb icon turns all pins off. Click a pin for a waypoint.
- Item tooltips show which professions use it, its main source, and your shopping-list progress.
- Loot recording: when you loot a reagent, Supplyline remembers the mob, node or fishing zone and the spot, and
  shows it under "Your loot records" and as purple pins. This fills gaps for brand-new Forever items.

## GatherMate2 and ForeverGather

If either addon is installed, Supplyline reads their saved herb, ore and fishing spots in-game and shows them
as extra map pins (and a "Saved in ..." list per reagent) for the reagents you view or track. Forever's node
variants (Poor Copper Vein, Wilted Peacebloom, Stunted Silverleaf) and Forever-only nodes (Heavy Thorium Vein,
Marefoil, Demonsage) are understood. Their data is never copied into Supplyline. Toggle with `/sl external`.

Commands: `/sl list`, `/sl add <link|id|name> [qty]`, `/sl clear`, `/sl pins`, `/sl learn`,
`/sl font <path>` (or `reset`), `/sl size <8-20>`.

## Font

Supplyline uses the **Teacin** font when it is registered with LibSharedMedia under the name "Teacin".
To point it at a font file directly: `/sl font Interface\AddOns\<YourFontAddon>\Teacin.ttf`.

## Data and accuracy

Built on 2026-12-08 from:

- **forever-db** (WoW Forever client tables exported by wago.tools via AllTheThings, QuestieDB's Forever data,
  real WoW Forever loot counts from Drop Tables and player recordings, plus VMaNGOS / cMaNGOS / pfQuest for Classic gaps)
- **Wowhead (WoW Forever)** node spawn maps for herbs, ore and fishing pools, plus **ForeverNodes 1.5.8** (MIT, by Lvcid;
  GatherLite 8.4.6's Wowhead-imported Forever database) to fill the node types not fetched directly
- **QuestieDB (Forever)** spawn positions, already converted to Forever's redrawn maps
- **cMaNGOS classic-db** for open-water fishing tables and skinning tables the Forever data lacks (marked in the UI)
- Recipe trainer fees and profession trainers from Gathercraft 0.2.7 (GPL-3.0; SkillUp Forever + QuestieDB)
- Hand-checked Forever tables: node skill requirements and scarce materials (Warcraft Wiki "Forever herbalism / mining
  techniques"), disenchanting by required level (wow-professions.com Forever guide), Malleable Essence of Nature
  (Wowhead Forever), Whimsyfin fishing spots (Wowhead catch logs via timesaver.gg).
- **wow-professions.com/forever**: Merchant's Favor recipe costs and standings, and the recommended farming spots and
  cloth drop-rate notes shown for Light/Medium/Heavy/Thick/Rugged Leather, Wool Cloth and Silk Cloth. Facts only, linked
  to the addon's own mob and map data; read their guides for the full write-ups.

Known gaps: Hyjal Berries and Exquisite Spices have no confirmed Forever source yet; some new Forever node IDs
(e.g. Silverleaf on Zephras Isle) have no recorded positions; Forever's new zones may have fishing loot the Classic
tables do not list. Loot recording fills these as you play. Recipes that exist only as leftover client data
(unnamed reagents, recipe items with no source) are left out.

## Licence

GNU GPL v3 (LICENSE.txt). The bundled data comes from GPL-licensed databases (QuestieDB, VMaNGOS, cMaNGOS) and
CC BY-SA 4.0 data (Drop Tables), so the addon is released under the GPL; see Licenses/ for every source's terms.
