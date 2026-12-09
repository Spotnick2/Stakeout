# Stakeout

**Watch for the NPCs you choose. When one shows up, Stakeout tells you and gives you a button that targets it in one click.**

Rare hunting, patrol watching, event NPCs, a quest mob that keeps hiding: add its name, go about your business, and react the moment it appears.

> **WoW: Forever (1.60.1).** Playing TBC Classic Anniversary? Stakeout 1.0.2 is still in the Files tab.

## New in 2.8.2

A round of fixes:

*   **Your list stays as you left it at login.** A name you remove, or a list you clear, in the first moments after logging in no longer comes back when your macros finish loading, and `/stakeout macro off` typed then sticks.
*   **No double alerts, no lost buttons.** Walking back to a watched NPC no longer alerts twice because an earlier one of the same name died late, and a button stays when the game hands its nameplate to another NPC of that name.
*   **Tooltips keep up.** A button's tooltip shows its alert turning on or off and its quest progress as they change, without moving the mouse.
*   **Quest buttons (experimental):** a mob first shown as "Unknown" gets its real name, a look-alike with the same name no longer gets its button or alert when Stakeout can tell their IDs apart, and at the cap of eight, a target two objectives share no longer leaves a third without a button.
*   **A friendlier first login.** A new character no longer gets a warning about a Blizzard bug.

2.8.1 made names match whatever their capitals. 2.8.0 brought an alert for a quest mob's respawn (Shift+right-click its button), **Customize buttons…** with a live preview of the buttons, the distance on the button, and nine more alert sounds.

## Never miss it

Type `/stakeout add Mother Fang`, or add names in the settings, and play. Stakeout watches **nameplates**, your **target** and whatever is under your **mouse**. When a watched NPC turns up, you get a chat message, a taskbar flash and a sound of your choice (26 of them, 7 more with DBM-Core).

## One click to target it

A button appears for each NPC found. **Left-click** targets it and puts your raid marker on it, so your group sees it too; **right-click** only targets it. The button stays while the NPC is in sight and goes when it dies or you lose sight of it.

Pick how the buttons look: icons, or rows with portraits, whole names and quest progress, in one or two columns. **Customize buttons…** shows a live preview while you choose what they display, down to the distance to each NPC.

## Quest mobs, too

Turn on the optional quest buttons and Stakeout shows the visible mobs your unfinished kill objectives name. With Questie, it adds the mobs Questie knows drop your quest items (it has no droppers for many of Forever's own items) and the NPC to turn a quest in to. Waiting for a respawn? Shift+right-click a quest button and Stakeout alerts you when one appears. With Questie, hunt mode gives you a button for the mobs that spawn nearby before you've seen one, to click until one is in reach.

## Your list stays

Stakeout keeps your list and settings between sessions, and can back the list up in character macros (up to three, roughly 30-40 names), which bring the names that fit back at login even if the settings ever fail to load.

## Good to know

*   Forever's client limits what addons can sense: nameplates, your target and your mouse do the finding. Nameplates reach about 40 yards; beyond that, Stakeout sees an NPC only when you target it or put your mouse over it.
*   Addons can't place raid marks on their own any more, so the mark comes from your click.
*   It's your list: Stakeout has no built-in rare database, and watches the names you give it.
*   Quest buttons are experimental and off by default.

## Getting started

Install, type `/stakeout` to open the settings, and add a name.

[Full guide and commands](https://github.com/Spotnick2/Stakeout#readme) ·
[Report an issue](https://github.com/Spotnick2/Stakeout/issues) ·
[Wago Addons](https://addons.wago.io/addons/rNkgwjNa)
