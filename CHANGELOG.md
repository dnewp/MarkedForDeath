# Changelog

Each release has a section headed `## <version>`. The release workflow posts that section
as the changelog on CurseForge and on the GitHub release, and stops if it is missing.

## 0.8.1

- Raid loot history for everyone, not only the master looter: Loot tab, History. It never clears itself.
- Choose the lowest quality it saves with Keep, in that view or in Settings. It starts at rare. Changing it never removes what is already saved.
- The history is for raids: dungeon loot is left out.
- Close the game completely and start it again after updating.

## 0.8.0

- A new look: the windows now wear WoW Forever's own bronze and leather, with gold headings.
- A tutorial for raiders, raid leaders and whoever hands out loot. Press Tutorial at the top of the window, or type `/mfd tutorial`.
- `/mfd whatsnew` shows what changed in recent versions.
- Close the game completely and start it again after updating. A `/reload` is not enough this time.

## 0.7.11

**Raid leader is master looter**

- The game only lets the raid leader be master looter. The roster now has a "Master loot to the raid leader" tick instead of a name. To let someone else give out loot, pass them raid lead.
- Older rosters that name another player still work: master loot goes to the raid leader.
- MFD waits to change the loot method while anyone in the raid is fighting.

**Handing out loot**

- If the game refuses a hand-out, you see its reason and the item waits in the trade queue. Click it to try again.
- An award to someone who is not on the loot window's list is refused.
- Opening the same corpse again no longer lists its items twice.
- Trading with a winner puts in everything they are owed, up to six items, whoever opened the trade. You still press Trade.
- An item is never put in the wrong player's trade, and is marked traded only when it has left your bags.
- Undo takes back an award given by mistake, until the item has been handed over.
- The trade queue is kept through a /reload or a disconnect, for two hours.
- A roll heard up to a second after the timer still counts.

Restart the game after updating: /reload is not enough for this version.

## 0.7.10

- Mark pack: a mob on your Rules list that isn't nearby no longer puts its icon on whoever you had targeted.
- Mark pack: when you have more kills than kill icons, spare icons are used for the extra ones.
- Rules tab: a new Mark column shows the icon each mob will get, or "no mark" with the reason when you hover.
- Raid check: someone drinking a buff tea or smoothie shows as drinking instead of missing food. If Well Fed hasn't come after 12 seconds, they show as missing food again.
- Raid check: more Well Fed buffs are recognised when the game isn't in English.
- `/mfd check missing` no longer says everyone has everything while someone is still eating or drinking.
- Added Broodweaver Arrax (Barrow Deeps) to the mob list.

## 0.7.9

- Elder Tangleclaw (Barrow Deeps): Fire, Water, Wind and Earth Totem and Crushing Waters are now in Find on the Rules tab, so you can put them in your kill order.

## 0.7.8

First release on CurseForge.

- Raid marks, crowd control and kill order by seat and mob rule.
- Raid check, death calls, roster, attendance and loot tools.
- New stat recorder for your stats and the raid's at each pull.
- Everything in one download.
