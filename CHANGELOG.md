# Changelog

Each release has a section headed `## <version>`. The release workflow posts that section
as the changelog on CurseForge and on the GitHub release, and stops if it is missing.

## 0.9.3

- Callout on the Raid check is easier to read: one line per buff with how many have it, then everyone who is missing it, like `Wisdom [12/15] missing: Ann Bee, Cid Dee`.
- Blessings are named: Kings, Might and Wisdom each get a line of their own. With too few paladins for all of them it asks for no more than your paladins can give, and does not guess which.
- Long name lists carry on in a second line instead of being cut off, and a callout can be up to eight lines.
- Warriors and rogues are no longer asked for Intellect or Spirit, or for more blessings than they can use.

## 0.9.2

- Raid check and My raid check know every flask, elixir and food buff in WoW Forever, in any client language.
- Raid check asks for three blessings at most, however many paladins came: Kings, Might and Wisdom are all Forever has.
- The raid leader tutorial shows how to bring in a kill order or roster you made on logsforever.com.

## 0.9.1

- The Deaths tab lists the bosses of Hyjal Summit and Barrow Deeps by name, not by a number.

## 0.9.0

**Raid cooldowns**

- A movable window shows who has battle res, Soulstone, Ankh, Innervate and more, and when each is back. It opens by itself when you lead or assist a raid. Pick the spells in Settings, or type `/mfd cd`.
- The game hides other players' casts in boss fights, so a time marked `~` is a guess. Raiders who also run Marked For Death share their real cooldowns.

**Marking and rules**

- The Rules tab knows the trash, adds and bosses of Hyjal Summit, Barrow Deeps and Onyxia's Lair. Type a name to find a mob, or press Find and add a whole fight or all the trash.
- Rules are listed by boss fight and the trash before it. A boss heading adds its mobs in the order to kill them.
- Marks start over at Skull for each fight. Mark pack marks one fight at a time and moves on when the boss dies. The arrows on the marking bar change it by hand.
- Give a mob its own mark without a job: right-click its rule.
- The instance list on the Rules tab and the bosses on the Deaths tab are raids only. Dungeon rules still work.
- Five raid bosses were listed under names the game does not use. Your rules for them are fixed at login.

**Healers and raid check**

- New Healers tab: pick who heals tanks and who heals the raid, then post it with one press.
- My raid check: a ready check in a raid shows what you are missing, enchants included. Any time: `/mfd me`.
- Battle and guardian elixirs are gone, as in the game: a flask, or any two elixirs, is enough.

Close the game completely and start it again after updating. A `/reload` is not enough for this version.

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
