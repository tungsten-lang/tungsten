# Trail & Error — Platte Valley

In March 1849, four families arrive on the Platte. You have forty weeks to secure Fort Kearny’s winter charter. House nine families and deliver eight lots of three tools each before the deadline. If your last family leaves, the expedition ends early.

This first playable scenario adapts the western frontier expedition from *Trail and Error*. The packing puzzle now leads into a town economy. The world, weather, travelers and repair rolls depend on the seed. Try a different loadout in the same valley to see what it changes.

## Play

Open **Platte.app**. Choose **Set out** to found Cottonwood. For a working town, choose **Week 7** or **Crossroads** on the opening screen. Both examples use seed 1849 and leave your personal save untouched until you choose to save.

**Try Crossroads first** — In week 15 a shipment of flour is already on its way to Willow Landing. The buyer promised $10. The current quote is $7. Open **Routes** with **F** and watch Hale’s plan as you pause and resume the flour route. Your shipment will arrive at the end of week 16 for the full $10 either way. You can also click **Keep 5** on Iron Crossing to hold timber back for construction.

**Your first two weeks** — Keep the saw, grain and rope. Found Cottonwood under the wagon. Select a nearby meadow and build a farm, then select pines for a logging camp. End the week. Build an iron pit on a bluff and a forge on prairie. Scout across the river to Fort Kearny to open the market. If you took different gear you may need another move or more timber.

**Your first decision in week 7** — Hale plans to take the marked pine stand. Open the Market and spend your last order on a bid of twelve grain to stop the claim. Alternatively, sell a lot of tools at the current price and keep your grain to welcome families. Your freight wagon automatically sells a lot at week's end if three tools remain after forging.

## Orders and trade

- Spend up to three orders each week. Each staffed workplace or freight route takes one family. Release a family at its current job before assigning it elsewhere.
- Each family eats one grain. River farms produce an extra grain. Rain helps and dry weather hurts. Frost sets in on week 36. A grain shortage costs one family that week.
- A staffed forge consumes two timber and one ore per tool. It can use timber and ore produced that same week. Each staffed mill converts three surplus grain into two flour after feeding the town and setting aside another week’s grain. When grain runs short, each flour can feed two families. The resource strip projects net changes, including automated deliveries.
- Build within two hexes of town. Welcome families at town and build cottages for more beds. Drive the wagon to distant prairie to found another settlement. All settlements share supplies.
- Sell at the fort from anywhere after the first visit. Sales reduce demand and prices recover over time. Build a road at Cottonwood and assign a teamster for one automatic shipment per week at a fixed $6. Manual shipments earn the market price.
- Every fourth week starting in week 8, Hale chooses a buyer based on its own stock, prices and your active routes. It pays for expansion and favors parcels that supply scarce inputs or compete with your trade. A bid at the fort prevents Hale’s fort sale and land claim. Hale may still sell to a regional buyer and drive down that price. Bids rotate between grain, timber and ore and do not count toward your eight deliveries.
- Scout to a **?** and resolve the encounter. Choose **Repack** to try the same valley from that traveler's camp. Cycle the leader on the packing screen with **P**. Eli builds for less timber, Mara adds one tool per productive week, and Ada earns an extra $2 per market sale.
- The journal compares the latest week completed in both runs. Save files keep your current expedition and unlocked perspectives. The comparison with your previous run lasts for the session. A new valley starts fresh.

## Regional freight

Visit Ada or Mara and resolve their encounter. On **Routes**, click a route name to locate the camp. A connection costs four timber and $5. Select **Run route** to assign a family. The shortest practical route from Cottonwood avoids Hale’s land and favors dry, level ground.

| Buyer | Send | Receive on delivery |
| --- | --- | --- |
| Ada at Willow Landing | 4 flour | 2 timber and the agreed price |
| Mara at Iron Crossing | 5 timber | 4 ore and the agreed price |

The wagon departs at the end of a week when enough cargo is ready. Travel takes one week per three hexes, rounded up. Demand recovers each week and drops after a sale. The invoice locks at departure. Incoming stock can be used in production the following week. **Pause route** frees the family while a load already in transit completes its trip. **Keep** holds one load back from exports. Only tool shipments to the fort count toward the charter.

## Controls

| Input | Action |
| --- | --- |
| Click a hex or its label | Inspect it and see available orders |
| 1–6 while packing, 1–7 in play | Toggle equipment or select a numbered order |
| Enter | Depart or end this week |
| WASD or right drag | Pan |
| Q / E, wheel, Space | Rotate, zoom, center on the wagon |
| L / M / J / F | Land, Market, Journal, Routes |
| H or ? | Open the field guide |
| F5 / F9 | Save or load |
| R | Repack this valley |
| N / P / T / C while packing | New valley, change unlocked leader, play week 7, open Crossroads |
| Esc | Leave the game |

Save manually before closing the window. The game keeps one journal at `~/.tureal/platte/expedition.trail`. Set `PLATTE_HOME` to choose another save directory. A journal contains the seed, available leaders and a sequence of validated player orders. Loading replays those orders into a fresh game.

## Build and verify

Run from `bits/tungsten-tureal` with the [Tureal prerequisites](../README.md). Metal is the default on a Mac with a Metal device. The portable renderer remains available on Mac and Linux. The game is single-player and silent. The new journal format reads 0.1.0 campaigns and preserves Hale’s earlier land choices when replaying their orders.

```sh
./compile --release -o build/platte platte.w
./build/platte
./build/platte --metal --crossroads
./build/platte --portable --crossroads
./build/platte --seed 1776
./build/platte --journal assets/Cottonwood.trail --capture build/town.png
./package-macos --platte
```

The Mac package is ad hoc signed for local testing. Look under `releases/Platte-0.2.0/` for the ZIP and checksum. The app includes both demo journals, shaders and raylib. Neither the app nor the player save needs the build tree.

```sh
export TUNGSTEN_BUILD_STORE="$PWD/build/store"
for file in spec/hex_grid_spec.w spec/platte_spec.w spec/platte_trade_spec.w; do
  ../../bin/tungsten "$file"
  ../../bin/tungsten run --interpret "$file"
  ../../bin/tungsten --ruby "$file"
done
./compile --release -o build/test_platte tests/platte.w
./build/test_platte --profile
./build/test_platte --compact
./build/test_platte --metal --profile
./build/test_platte --metal --compact
```

The hidden player checks exercise pointer selection, action buttons, save and load, freight reservations, deliveries, bidding, alternate leaders and a winning game. Captures go under `build/` by renderer and size. The optional profile measures 90 rotating frames after eight warm-up frames without display pacing. Close running players and compilers before using `./clean`.
