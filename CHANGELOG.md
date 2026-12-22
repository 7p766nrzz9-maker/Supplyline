# Supplyline changelog

Newest first. The version number is in `Supplyline.toc`.

- **Supplyline 1.1 (official release).** Everything since 1.0.1, which was tested as builds 1.0.2,
  1.1.0 and 1.1.1. This release adds four textures in `Media/UI`: restart the game fully, not just
  `/reload`, the first time.
  - **Combo routes.** With both Mining and Herbalism, one loop covers ore and herbs (the "Mining + Herb"
    switch in a reagent's Farming Route). Ore shows cyan and herbs emerald on the route window, the minimap
    and the browser map, and the zone's estimate counts both: "Mining + Herb · ~94g/hr".
  - **Auto-chain the next goal.** When the route's reagent reaches its shopping-list amount, a card on the
    route map shows "20/20 Thorium Ore" and a "Switch → Mithril Ore" button for the next item still to get.
    Close it to keep going.
  - **Respawn-aware pacing.** A small three-part strip on the route footer (emerald, cyan, amber) compares
    your lap time with the respawn estimate. Amber means "Ahead of spawns · Widen loop". Hover for the
    numbers. Updated with the gold line once a second, no extra timers.
  - **Top Craft → Sell.** A Home card with the three known recipes that make the most profit on the
    auction house: reagent cost against the sale price after the 5% cut. Click one to open the recipe.
  - **Personal Run History.** Finished runs (3+ minutes or 3+ items) are saved, up to the last 50. Home
    shows zone, real gold an hour and duration, with a chart of your recent runs; switch between most
    recent and best.
  - **Learn At Your Level.** Open a profession in the Recipes tab and a new section at the top lists every
    recipe your skill allows that you don't know yet, grouped by where you get it: From A Trainer (with the
    fee), From A Vendor, Drops (with the drop chance), Quests, Reputation, and Not Available To You Yet.
    Vendors and drops are sorted under small zone headings, and Enchanting names drop the "Enchant"
    prefix so nothing is cut off. Click a recipe for the full details and a waypoint. Open your profession window once so
    recipes you already know are left out.
  - **Azeroth Commerce Authority recipes marked.** Every recipe bought with Merchant's Favor carries an
    "ACA" tag in recipe lists (Horde characters see "DSL" for Durotar Supply and Logistics), has its own
    group in Learn At Your Level with the Favor it costs, and its source section is titled with the
    faction's name.
  - **Rank headers never cut off.** Your skill now sits on the right ("You 265  ·  118") instead of
    "(you: …)" after the range, and any header that still doesn't fit steps down a font size.
  - **Contested zone memory.** Supplyline remembers, for 48 hours, how many node spots on your routes stood
    empty in each zone. A zone where half or more were empty shows "High traffic" in Farming Route rankings
    and on Home, and the best quiet zone below it shows "Quiet backup". Nothing is hidden or blocked.
  - **Border beam.** The recommended box (Buy or Farm) has a soft cyan streak sweeping along its top
    border every 3.2 seconds. It follows the recommendation and stops when the box isn't showing.
  - **Rolling gold counter.** The route footer's gold an hour and earned value roll to each new number
    over 0.3 seconds instead of jumping. They snap when the window has just opened.
  - **Toast pills.** Small notes stack above the route footer: "+1 Thorium Ore · 20s" when you gather,
    a green "20/20 Thorium Ore Complete" when a goal is reached, and "Lap 3 complete · 4:12" each lap.
    Up to three at a time; each fades out after about 2.4 seconds and the rest slide into its place.
  - **Gradient sparklines.** Charts on Home, the route footer and the session history have a soft cyan
    fill under the line and a small glowing dot on the newest point, and fade in when they appear.
  - **Grouped Quick-Jump.** `/sl find` sorts results under RECENT, REAGENTS, RECIPES and ZONES / ROUTES
    (recipes are new: click one to open it), and a cyan bar glides to the row you pick with Up/Down. The
    window grows or shrinks to fit the results. Enter opens, Esc closes.
  - **Micro-interactions.** Small animations that play when something happens, and stop when it's done:
    the POV | Map switch slides its cyan pill across; the route's next node has a slowly turning dashed ring
    that breathes, and drops into place with a ripple whenever the target changes; setting a waypoint drops its
    pin on the browser map with a ripple; a finished line in the tracker or the Shopping list gets a green check
    that pops in; the sound switch glides and turns solid cyan, and the route window's padlock bounces and
    changes colour; search boxes (the browser and `/sl find`) light a cyan ring while you type; skill bars on
    Home and the tracker's progress bars ease to their new length; switching tabs fades the new tab in with a
    small upward settle; and map pin hover cards fade in (moving straight from pin to pin doesn't blink). Four new
    textures in `Media/UI` (DashRing, RippleRing, CheckCircle, SearchGlow): restart the game fully, not just
    `/reload`, the first time.
- **Rank headers (1.0.1).** Apprentice, Journeyman, Expert and Artisan are now rounded header bars with the larger title font. They are taller than a row and easier to click, and each still opens and closes its group.
- **Supplyline 1.0 (official release).** The first official release of Supplyline. Builds 3.14.28 through 3.14.39 were alpha builds.
- **Profession header outline removed (3.14.39).** The header inside a profession no longer has the cyan border
  around it.
- **A taller profession header (3.14.38).** The header inside a profession is now twice as tall (52px): a 40px
  round profession icon, the name in the large title font with the count on its own line underneath, and the
  Alliance and Horde buttons stacked on the right. The list moves down while it shows, and back up on the
  profession cards.
- **A bolder profession header (3.14.37).** Inside a profession, the title bar is now a dark pill with a
  cyan edge, the profession's icon in a circle, and its name in the large title font and the profession's colour.
  The count shortens to just the number when space is tight, then moves to the bar's hover tooltip, so long names
  keep their full size and are never cut off.
- **Map-focused route window and POV GPS mode (3.14.36).** The map now takes most of the route window:
  the "Next" row is gone, and a status pill on the map shows distance to the next node, nodes up and the lap.
  The gold panel is a 2-line footer (gold per hour, status and estimate; time, best item and earnings), with the
  full breakdown on hover. A new POV | Map switch, top-right of the map, turns on a heading-up GPS view: the map
  zooms in around you and turns as you turn, under a fixed arrow, so the route straight ahead always points up.
  Route lines, node dots and the next-node ring now stay the same crisp size at every zoom, and respawning nodes
  (an estimate) are smaller and muted. Skip, Reverse and Stop moved under the switch. New `Media/UI/Chevron.tga`.
- **Header, tabs and panes checked against the reference (3.14.35).** The 48px panoramic HeaderBg.tga header with a
  high-contrast centred Supplyline title, the floating cyan active-tab bar with its TabGlow.tga halo and hover states,
  the matte WindowBg.tga backdrop with 70% cyan pane outlines, and the Profession Title Bar (f.profBar) with its 16x16
  Arrow.tga back button, all verified. Long profession names now always fit the bar instead of being cut off.
- **Cartographer header and panes (3.14.34).** The window has a taller 48px header with a panoramic gathering-map
  strip and a centred, high-contrast white "Supplyline" title; Sound, Scale, ? and close sit on its centre line. The
  selected tab is bright white over a floating cyan bar with a soft glow that glides between tabs; other tabs are
  muted grey and brighten with a faint cyan underline on hover. A matte backdrop sits behind the panes, and the list,
  zone map and details (and the Home and planner pages) have 70% cyan outlines with softly rounded corners. Inside a
  profession, a Profession Title Bar replaces the back row in the list: a round back button with the 16x16 arrow, the
  profession's name and count, and the Alliance and Horde trainer buttons on the right. New images need a full game
  restart, not just /reload.
- **Hover note (3.14.33).** Farming Route zones explain their estimate on hover: share of spots assumed up, solo
  farming, the 5% AH cut, and that your own rate replaces it after 10 minutes on the route.
- **Honest farm & gold-per-hour estimates (3.14.32).** Farming estimates now model active spawn-pool density (~25% of
  database nodes up at once, ~45% for mobs), apply per-item node drop chances so gems and rare procs don't use ore/herb
  yields, unify Verdict and Route pricing through `Prices.Estimate` with a 5% AH cut, and round unmeasured estimates to
  whole gold.
- **Map follows the Farm card (3.14.31).** The zone map's recommended zone is now the Farm card's zone, so they always
  agree, and its card has a crisp 2px cyan border. Close buttons use a plain X so no font can show a missing-glyph box.
- **More gathering spots (3.14.30).** 2,302 extra herb and ore node positions across 34 node types (Copper to Black Lotus),
  merged into the data build. More pins on the map and fuller, better-spread farming routes.
- **One command (3.14.29).** Supplyline's only slash command is now `/sl` (any case). The old `/supplyline` and `/ra`
  aliases are gone.
- **Quick-Jump recents and keys (3.14.28).** With nothing typed, Quick-Jump lists the last 5 items or zones you looked up or
  farmed. Up/Down move a cyan highlight and Enter opens it; a hint line explains the keys. Tracker rows gain "Start farm
  route" on their right-click menu.
- **Honest gold per hour, no guards (3.14.27).** The Farm card's gold an hour and minutes now come from the same items-an-hour
  estimate as everything else (it was dividing by a different price and could read ten times too high). Gold an hour
  is shown only on the Farm card, not above the zone map. Guards and town NPCs of either faction are never a drop or
  skinning source, and farming recommendations, routes and Best Overlap Zones only use open-world zones, not dungeons.
- **Fixes for 3.14.25 (3.14.26).** Quick-Jump opens with a working search box and finds zones; the tracker and Quick-Jump
  show each item's real source marker (ore, herb, drops, skinning, vendor or fishing); long names in Quick-Jump shrink
  instead of being cut off.
- **Help update, Tracker source icons & Quick-Jump (3.14.25).** Updated the Help Map pins and Commands cards to match teardrop pins, ore/herb markers, cluster zoom and respawn estimates; added each item's source icon to floating Shopping List rows; added Quick-Jump search (/sl find or key binding) for instant route/map jumps.
- **Tidier package (3.14.24).** Images sorted into Media/Brand, Media/Markers and Media/UI; two unused images removed;
  the change history moved out of the README into this file, and the README now shows the folder layout.
- **Respawn timers clearly marked as estimates (3.14.23).** Timers show a ~, the pin info card, Route Options, the route window
  and a one-time chat note say WoW doesn't publish respawn times and a node may come back elsewhere in the zone. The
  zone map key and the Home map key have a Respawning (estimate) example; hover its ? for the full explanation.
- **Respawn timers on map pins (3.14.22).** A gathering pin you've just looted turns grey, a cyan ring fills as it
  respawns, and a small pill counts down the time left. Hover it for the estimate; set the time in Route Options.
- **Respawn timers fixed (3.14.21).** Passing a node that is still respawning no longer restarts its timer, the timer starts
  when you loot the node, and timers carry over /reload and logging out (for up to an hour).
- **Colorblind Gather colour (3.14.20).** Gather pins in the colorblind-safe palette are blue-green #2EC4A0 instead of cyan,
  so they no longer look like Fishing or the cyan accent.
- **Fixes for 3.14.18 (3.14.19).** Combat dimming now really dims, route lines follow the colorblind palette, the export
  window scrolls with the mouse wheel, and Best Overlap Zones no longer slows the Home page.
- **Overlap zones, route chaining, session ledger & accessibility (3.14.18).** Home shows Best Overlap Zones for multi-item shopping trips; finishing a route item offers a Switch toast to the next item; Bindings.xml adds keybinds for Next/Skip and Reverse (/sl next); stopping a route prints a session summary; /sl export copies learned Forever spawns; Route Options adds combat dimming and a colorblind-safe pin palette (/sl cb).
- **Tidy-ups (3.14.17).** Close buttons use the Teacin ✕ and counts use × (plain x if Teacin isn't loaded). The herb sprout
  is centred in its ring, and the Gather filter shows the sprout and pickaxe together.
- **New ore and herb icons (3.14.16).** A new pickaxe for mining nodes and a twin sprout for herbs.
- **Ore and herb nodes told apart (3.14.15).** Mining nodes show a pickaxe and herb nodes a leaf, on map pins, zone map dots,
  the map keys and route titles. Both keep the green Gather ring and the one Gather filter.
- **Readable over bright ground (3.14.14).** The shopping list tracker and the glass route window keep a text shadow, since they sit
  straight over the game world; text inside windows stays shadow-free.
- **Final UI polish (3.14.13).** Replaced the stock ready-check icon on completed pins with a custom Supplyline check badge, added a smooth fade-out to the Undo toast, and added a cyan ring glow and hover pop to the minimap button.
- **Cleaner, lighter text shadows (3.14.12).** Removed heavy drop shadows from body and small UI text and softened header shadows so Teacin stays crisp on dark panels.
- **Bouncier pin hover and distinct sound (3.14.11).** World map pins and browser zone map dots now pop with a crisp overshoot bounce anchored to their exact spot and play a distinct pin sound (/sl sound toggles it).
- **Refined teardrop pin icons and spacing (3.14.10).** Bolder, higher-contrast source icons (oak leaf and pickaxe, crossed broadswords, three claw slashes, stamped coin, fishhook) and tactile rings with a cleaner dark margin inside the teardrop rim, matched across map pins and the map key.
- **Pins lift on hover (3.14.9).** A map pin grows slightly from its tip, rises above its neighbours and gives a
  soft tick (/sl sound turns it off) while its info card is open.
- **New source markers everywhere (3.14.8).** Gather, Drops, Skinning, Vendor and Fishing each have their own ring
  (solid, dashed, gear, double, wave) and icon (leaf and pickaxe, crossed swords, claw marks, stamped coin, fishhook) in
  new colours, on map pins, zone map dots, the map key, list headings and the route window. Flat slate teardrop pins with
  a cool-grey rim.
- **Teardrop map pins (3.14.6-3.14.7).** World map pins are bevelled dark teardrops with a silver metal rim whose
  tip points at the exact spot; the recessed round head holds the source's tactile marker (its ring shape with its
  symbol inside, as on the map key). Clusters show a larger, crisp ×12 pill; finished items turn grey with a tick.
  Pins are bigger (36px) so the bevel reads in game.
- **Your game is the source of truth for skill levels.** Patterns, plans and formulas are checked against your client
  (the "Requires Tailoring (260)" line), trainers when you open them; corrections are saved and built into the data.
  `/sl skills` lists what changed, `/sl skills scan` checks everything again.
- **Honest gold per hour.** Estimates use the mob's real drop chance and a careful price (the lowest market value any
  source gives, never one silly listing), are marked "about", and switch to your own measured runs after 10 minutes.
  Mobs friendly to you are never part of a farm route.
- **Maps.** Every zone map is fog-free; fishing pools and spots have maps; pins are round, show the item's icon in a
  ring whose shape gives the source, turn grey with a tick when your shopping list is covered, and group into a
  count when you zoom out. The world map mirrors the window's dots.
- **Window.** Resize from the bottom-right corner, zoom with the scale slider (60-130%), profession cards on the left,
  rounded hover pills, smooth scrolling, soft shadows and an opening animation. A Sound switch (or `/sl sound`) turns
  Supplyline's sounds on or off.
- **Routes.** The route window has a pulse on your target, a smoothly turning arrow, outlined route lines, Skip,
  Reverse and Stop on hover, a gold-per-hour line chart and an optional glass (borderless) look.
- **Shopping list.** Progress bars, a done count, a flash and a sound when an item is complete - announced once, not
  again on every login.
- **Auction house.** "Scan the reagents" reports in chat when it starts, halfway, and when it finishes or stops.

**3.0:** the window opens on a **Home** page (what to farm where you stand, your route and gold per hour, shopping
list, professions and crafting plan). Reagents and Recipes start with the **professions** - click one to see only what it
uses. Every item and recipe opens with an **answer card**: the best way for you to get it (buy, gather, make or which
mob), buttons to do it, and **buy or farm** (what buying costs against how long farming takes). **Only what I can use**
hides sources blocked by faction, level, skill or reputation. The **Crafting planner** adds up every reagent for the
crafts you plan, works out parts you can make yourself, checks your bags and bank, prices what's missing and fills your
shopping list.

A welcome window opens on your first login; `/sl welcome` brings it back and `/sl tour` (or the **?** button in the
window) walks through every feature. Every window uses the same black, grey and cyan look.

Where to farm every profession, Mining and Cooking reagent in **World of Warcraft: Forever** (client 1.60.1, Interface 16001).
Author: **Teacin**.
