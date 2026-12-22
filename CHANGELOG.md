# Changelog

## v2.9.0 - 2026-12-22

### Added

- **Show watched NPCs before they're seen** (off by default; under the watch list in the settings, or
  `/stakeout unseen on`): every NPC on your watch list gets a button, so you can click one to check whether a rare
  is up (#134). An NPC not seen yet is marked as such (its picture is greyed out in the Icons layout), and its button
  stays after it dies or leaves. An NPC you watch that is also a quest target keeps only its watch button. A click that
  targets nothing means the NPC isn't in targeting reach, or isn't up. With only its corpse in reach, a click targets
  the corpse, with no alert and no mark, unless **Skip dead mobs** is on.

## v2.8.2 - 2026-12-08

### After updating

- A name already in your saved watch list that holds a line break or another control character (a paste gone
  wrong) stays in your list and in the settings, but is no longer written to the macro backup or to Export
  (#124), so a backup can't bring it back. To keep it backed up, remove it and add the name again as the game
  spells it.

### Fixed

- A name removed, or a list cleared, in the first moments after login no longer comes back when the character
  macros finish loading, and a `/stakeout macro off` typed then stays off (#110). Until they load, `macro off`
  says it will delete the Stakeout List macros once they have, as `macro on` already did.
- A watch-list name holding a line break or another control character is refused when added, with a message,
  and the other names in the same paste are kept (#124). Each backup macro stays its marker and one add line, so
  every other name comes back.
- The late death of a watched NPC seen earlier no longer re-arms the alert of a later one of the same name, so
  walking back to the later one doesn't alert twice (#113). Stakeout also stops keeping every watched NPC it ever
  saw for the session; reset and clear drop them.
- A watched NPC's nameplate that the game hands to another NPC of the same name keeps its button when the first
  one's death arrives late (#114).
- A button's open tooltip now updates when its alert is turned on or off, or its quest progress changes, without
  moving the pointer, and stops updating once another tooltip takes its place (#116). With the tooltip's distance
  turned off, hovering no longer runs range checks for it.
- The distance no longer reads "over N yd" when a range check that answered before can't be read any more; it
  says nothing instead, unless other checks still answer (#120).
- A character's first login no longer blames a Blizzard bug for not reloading its settings. With no saved
  settings and no macro backup, Stakeout now says only that none were found, and how to keep the list in a macro
  (#118).
- The description in the AddOns list now says what the clicks do: the left click targets and marks (marking can be
  turned off), the right click only targets (#117).
- Quest targets (experimental):
  - A quest mob first seen as "Unknown" gets its real name on its button and in its targeting macros as soon as
    the game names it, or when combat ends (#111).
  - A creature that only shares a quest mob's name no longer gets that mob's button or alert when Stakeout can
    read both NPC IDs (#112). When the game hides the creature's ID, the name still decides.
  - At the cap of eight buttons, a target that serves two objectives no longer leaves a third one without a
    button (#119).

## v2.8.1 - 2026-12-06

### Changed

- Stakeout no longer saves the client build in its settings (#85). Only development copies used it, for a login
  note that's gone too.

### Fixed

- Watch-list names match whatever their capitals (#86): `diseased wolf` finds a Diseased Wolf, and its button
  targets it by the game's spelling. Adding a name already listed in other capitals says it's listed, and
  `/stakeout remove` takes any capitals.

## v2.8.0 - 2026-11-28

### Added

- **An alert for a quest mob**, for respawn waits: Shift+right-click a quest button to have Stakeout tell you
  (chat, flash and your sound, as for the watch list) when one appears on a nameplate, about 40 yards. A small
  mark shows on the button while it's on; Shift+right-click again turns it off. It works in combat too.
  - Like the watch list, one that walks out of range and back within a minute doesn't alert again. When the one
    you saw last dies, its respawn alerts at once.
  - It stays on while the mob is out of sight, and goes when you no longer need it for a quest.
  - With hunt mode, a mob you're waiting for keeps its button to Shift+right-click.
- A quest button's tooltip says "Shift+right-click: alert when one appears", or that it's on.
- Nine more alert sounds, from NodeRadar: Minimap Ping, Sonar Ping, Radar Ping, and six of its own (Sonar, Radar
  Blip, Deep Sea Sonar, Bell Chime, Notification, HUD Ping).
- **Customize buttons…**, in the settings: a panel beside them with a live preview of the buttons. The
  layout, the button icon and the scale moved there, and you choose what the buttons and their tooltips show:
  - on the buttons: Portraits (off: always the icon), Names and Progress in the lists, Labels under icons, and
    **Distance**, new: the approximate distance on the button while its NPC is in sight (off by default);
  - in the tooltip: the distance, the quest lines and the click hints, each on its own.

  Everything starts as it was. A change in combat reaches the real buttons when the fight ends.

### Changed

- Shift+right-click on a quest button no longer targets and marks the mob (it ran the left-click's macro).
  Right-click and left-click are unchanged.
- **A mob button no longer clears a corpse it targets.** The game picks the unit; with a live one in reach it
  picks that one, and with only corpses around it can pick a corpse, which now stays your target (never
  marked), so you can tell "they're dead" from "wrong place". Settings, Target frame, **Skip dead mobs** clears
  a corpse again, as before.

## v2.7.0 - 2026-11-25

### Added

- A list layout for the target frame: Settings, Target frame, **Layout**, or `/stakeout layout list`. Each
  button becomes a row with the NPC's portrait, its whole name and, for quest targets, the progress ("3/10",
  "turn in", "talk"). A name too long even for the widest row ends in "..."; its tooltip has it all. Rows are grouped under Watch list, NPCs and Quest mobs. *List, two columns*
  (`/stakeout layout list2`) puts two rows on a line. Icons stays the default.
- In the lists, a row shows a shadowed portrait until its NPC has been seen, and a quest mob hunt mode found but
  you haven't seen yet has a grey name ("not seen" when there's no count).
- The button of your current target has a gold outline, in every layout, in combat too.
- A target frame too big for the screen at the chosen scale (a long list at 300%) is shrunk to fit, so every
  button stays in reach. It goes back to your scale when it fits again.
- Changing the target frame's scale (the slider, or the fit above) keeps it where it is on the screen. The saved
  position now records the scale it was taken at.

### Fixed

- Clicking a target button over and over no longer shows "You can't do that right now" once the mob is dead or
  none is in reach. The click now only marks a live target.
- Hunt mode only gives a button to quest mobs with a spawn within about 80 yards of you (the button goes past 100),
  instead of every spawn on the map. Clicking it targets one if one is in reach.
- A button keeps its NPC's portrait once you've seen it, even after the NPC is out of sight or the button moves,
  instead of going back to the icon. Stakeout keeps up to 30 portraits. An NPC you first see mid-fight gets its portrait
  too.
- The settings' line under "Show quest mobs before they're seen" no longer runs past the window's edge.

## v2.6.0 - 2026-11-18

### Hunt for quest mobs you haven't seen yet

A new option for the experimental quest targets: "Show quest mobs before they're seen" in the settings window,
or `/stakeout quests hunt on`. With Questie installed, the mobs your unfinished quests want (to kill, or that
drop a quest item) get a button as soon as Questie knows they spawn on your map, nearest first, instead of only
once a nameplate shows them. Click it to look for one beyond nameplate range: if one is in reach it becomes your
target. Mobs you can see still come first. Off by default.

## v2.5.0 - 2026-11-06

### Quest targets use Questie's data

With Questie installed, the experimental quest targets now know more: the mobs that drop a quest item get a
button once you see them, and the NPC to turn a finished quest in to (or a trainer a quest sends you to) gets a
button while you're within about 80 yards of where Questie says they stand. Without Questie nothing changes.
Questie has no droppers for many of Forever's own quest items, so those still get no button.

### Left-click marks the target

A button's left-click now targets the NPC and puts your raid marker on it, as RestedXP's buttons do, and clicking
again keeps the mark. Right-click only targets, for when you don't want to change a group's marks. The setting is
now called "Mark the target when you click"; turn it off to never mark.

### Buttons are centred

The buttons in the Stakeout frame are centred, and a button alone on its line has the frame's full width for its
name.

## v2.4.0 - 2026-11-06

### Quest targets in the settings window

The experimental quest target buttons now have a checkbox in the settings window (`/stakeout`), under
"Quest targets". It's the same switch as `/stakeout quests on`, and still off by default.

## v2.3.0 - 2026-10-22

### The nameplate range setting is gone

On Forever, nameplates appear at about 40 yards whatever the setting says, so raising it never made plates
reach further. Stakeout no longer changes it. Beyond nameplate range, hover over or target an NPC to detect it.

### Distance in target tooltips

Hover a target button to see roughly how far its NPC is (for example, "Distance: 25-30 yd"). It updates as
the NPC moves while a nameplate, your target or your mouse shows it. The method comes from NameplateDistance by Nedyar.

### Experimental quest targets

Off by default. Type `/stakeout quests on` to try it: a mob you see whose
name is in one of your unfinished kill objectives gets its own button (left-click targets a live one,
right-click also marks it). That's all it does for now. Turn-in NPCs and the mobs that drop quest items need
quest data from Questie, which comes later. Like your other settings, it's off again after a full restart
while the beta doesn't reload addon settings: type the command again.

### Target buttons skip corpses

Once you'd killed a few of a mob, clicking its button could target one of the dead ones lying nearby.
Now the click targets a live one when one is in reach, and otherwise leaves you with no target.
Right-click never marks a corpse either.

## v2.2.0 - 2026-10-22

### A choice of look

Stakeout's windows can now wear **Glass**, a smoked glass look shared with other glass addons, or stay
**WoW Forever**, the look they always had and still the default. Pick it under **Look** at the bottom of the
settings, or type `/stakeout look glass` (or `forever`). It applies to every Stakeout window after a `/reload`.

**With Glass UI installed**, Stakeout wears Glass UI's look by default: its glass, its tint and its accent colour
on the section titles. To use your own look instead, untick **Use Glass UI appearance** under Look (it shows
only while Glass UI is loaded), then `/reload`.

Like your other Stakeout settings, the look and that switch don't survive a full restart of the game while the
Forever beta still doesn't reload addon settings (a Blizzard bug). A `/reload` keeps them.

### The settings window, rearranged

- Two columns: your watch list and its macro option on the left, the other settings on the right.
- An empty list says so ("No NPCs tracked"), and the count reads "3 tracked".
- Checkboxes no longer run into the line below them.
- A few names changed: **Keep the list in a character macro** is now **Save list in a character macro**,
  **Clear All** is **Clear list**, and **Raise nameplate range** is **Increase nameplate range**.

### Also

- The export window opens on top of the settings window instead of behind it.
- Stakeout is now also published on Wago Addons and as GitHub releases, which addon managers like WowUp can
  install from.

## v2.1.2 - 2026-10-04

- No more "Client build changed: ... Check the API dump and re-measure." message at login. That note is meant for
  the addon's developer, and 2.1.1 showed it to everyone by mistake whenever Blizzard patched the Forever beta.
  Stakeout keeps working on newer builds, and there was nothing for you to do about it. Nothing else changes.

## v2.1.1 - 2026-10-04

- No more "Tested on client build ...; this is ..." message at login. It appeared whenever Blizzard patched the
  Forever beta, but Stakeout keeps working on newer builds and there was nothing for you to do about it.
  Nothing else changes.

## v2.1.0 - 2026-09-24

### Your watch list can now come back by itself

The Forever beta still doesn't reload addon settings (a Blizzard bug), but character macros do survive.
Type `/stakeout macro on`, or tick **Keep the list in a character macro** in the settings, once.
From then on:

- Stakeout keeps your watch list in a character macro called **Stakeout List** (plus *Stakeout List 2* and *3*
  for long lists) and updates it whenever the list changes.
- At every login, your list is restored from it automatically, with nothing to click.
- Three macros hold roughly 30-40 names of typical length. If your list is longer, Stakeout tells you which names won't
  fit and so won't come back after a restart.
- It uses one character macro slot, or up to three for a long list. `/stakeout macro off` deletes them.
- Stakeout only ever touches its own macros. They start with a `#stakeout` line, so your own macros are never
  changed, even one you named "Stakeout List" or filled with `/stakeout add` lines from Export.

If you turn it on right after logging in, before your macros have loaded, Stakeout waits a moment and then turns it
on. Changes made in combat are written to the macro when combat ends.

### Also

- Very long NPC names (over 100 bytes of text, which is 100 letters in English and fewer in some other alphabets)
  are refused. No NPC has a name that long, and the limit keeps every name small enough for a macro.

## v2.0.0 - 2026-09-24

**Stakeout now runs on World of Warcraft: Forever.** This version is for Forever only. TBC Classic Anniversary
players can keep using 1.0.2, which stays available on CurseForge. There will be no further TBC updates.

Forever is still in beta, and Blizzard has changed what addons are allowed to do there. Some of what
Stakeout did on TBC is no longer possible, so please read what changed below.

### Your watch list resets every session (a Blizzard beta bug)

The Forever beta client saves addon settings but never loads them back, for any addon. Every
login starts with an empty watch list and default options. Until Blizzard fixes it:

- Add several NPCs at once: `/stakeout add Mother Fang; Gruff Swiftbite; Fedfennel`
- **Before you log out**, while your list is still there, open **Export** in the config (or type
  `/stakeout export`). It gives your list as ready-made `/stakeout add ...` lines. Put each line in its
  own macro, or keep them in a text file, and use them after you log in. Export can only copy the
  list you have now, so it can't recover a list that is already gone.

Stakeout tells you at login while the bug is present, and stops saying so once your settings come back.

### Removed: proximity scanning

On Forever, the targeting trick Stakeout used to sense NPCs outside nameplate range fires for every name,
whether the NPC is there or not, so it can't detect anything. It's gone, and so is its option. Detection now uses
**nameplates, your target and your mouseover**. Stakeout raises your nameplate range (the Forever default
is 45 yards) so plates reach further.

### Changed: raid marks are now a right-click

Addons can no longer place raid marks on their own. **Right-click** a Stakeout button to target the NPC
and mark it in one click. Right-click again to clear the mark. Pick the marker in the config; turn the
right-click mark off there if you don't want it.

### Also new

- Two NPCs with the same name keep their button until **both** are dead.
- Once Stakeout stops showing an NPC, it stays quiet for 60 seconds before it can alert again, so walking
  in and out of range doesn't spam alerts. If you saw it die, it alerts again straight away when it respawns.
- An NPC whose name loads a moment late is still caught.
- A player's pet that happens to be named like a rare is ignored.
- The Stakeout frame never moves or changes during combat; changes wait for the fight to end.

### Sounds

Nine sounds that Forever refuses to play were removed (the four bells other than Dwarf/Gnome, Ogre War Drums, Troll Drums,
Fireworks, Goblin Spring, Gnome Yell). If you had one selected, Stakeout uses Raid Warning. The DBM-Core
sounds still work when DBM is installed.

## v1.0.2 - 2026-04-23

### Added
- Alert sound selection: choose from 30 sounds in the Alerts config section. Includes UI alerts (Raid Warning, Ready Check, Whisper, Alarm Clock), creature sounds (Murloc Aggro, Loatheb), bells (Alliance, Horde, Night Elf, Karazhan, Dwarf/Gnome), horns (Horn of Awakening, Horn of Cenarius, Dwarf), nautical (Foghorn, Boat Warning), PvP sounds, atmospheric sounds (Ogre War Drums, Troll Drums, Fireworks, Goblin Spring, Gnome Yell), and 7 additional sounds if DBM-Core is installed (Algalon, Illidan, Kil'Jaeden, Air Horn, etc.). The selection previews immediately on click and is saved per character.

## v1.0.0 - 2026-04-08

Initial release
