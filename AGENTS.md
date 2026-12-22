# Stakeout Agent Instructions

Trust these instructions. Search the codebase only when information here is incomplete, stale, or
appears incorrect.

## Review policy

Use `$wow-addon-review` as the shared source of truth for review routing, committed-diff scope,
client/API evidence handling, validation, finding format, and merge-readiness verdicts.

Repository-specific additions:

- Post every pull-request review and follow-up review on the PR, then link the posted review in the
  final response.
- The API reference is the highest build of
  `C:/Projects/WoW/References/Forever/api/forever-api-<version>.<build>.md`. Runtime measurements live in
  `docs/FOREVER-PROBE.md`; addon-agnostic Forever findings live in
  `C:/Projects/WoW/References/Docs/PORTING-TBC-TO-FOREVER.md`.
- For an adversarial second opinion on a plan or a risky diff, use `/codex-consult`
  (`.claude/skills/codex-consult`).

## What This Repository Is

Stakeout is a World of Warcraft addon for **WoW: Forever 1.60.1** (Interface `16001`). The player
keeps a watch list of NPC names. When one shows up on a nameplate, as the target or under the mouse,
Stakeout alerts (sound, taskbar flash, chat) and shows a clickable button that targets it by exact name.

**TBC Classic Anniversary is no longer supported.** v1.0.2 was the final TBC release. It stays
downloadable on CurseForge, and the code is archived on the `tbc-anniversary` branch / `v1.0.2` tag.
Don't add flavor branching for it.

Forever is *Vanilla content running on Blizzard's Retail (Mainline) codebase*: content assumptions
are Vanilla, API assumptions are Retail. Read `C:\Projects\WoW\References\Docs\PORTING-TBC-TO-FOREVER.md`
before touching an unfamiliar API.

What the port (#4) removed, because the client forbids it: proximity scanning, addon-placed raid marks,
and the combat log. See below. Don't reintroduce them.

## Repository Layout

- `Stakeout.toc`: manifest (interface, SavedVariables, `OptionalDeps: GlassUI, QuestieDB`, load order): the
  embedded LibGlass-1.0, then `Theme.lua`, `Range.lua`, `Stakeout.lua`, `Customize.lua`, `Quests.lua`, then
  `QuestieData.lua`.
- `Theme.lua`: the windows' look (#28). WoW Forever (the backdrops, the default) or LibGlass's reflective
  glass (`C:/Projects/WoW/References/Docs/LIBGLASS-WINDOW-STYLING.md`), fixed once a session from
  `StakeoutDB.theme`, so a new choice applies after a `/reload`. Every LibGlass call is here. Its helpers
  return false under WoW Forever and the caller paints its own backdrop, unchanged. With Glass UI loaded it
  follows Glass UI's suite by default (GlassUI#152: its material, body and accent; `StakeoutDB.followGlassUI`
  turns it off, reported as `declined`). Not live: asked once at `ADDON_LOADED`, reported with `live = false`.
- `Range.lua`: how far a button's NPC is, for its tooltip (#46). Brackets the distance with spell, item and
  interaction range checks (addons can't read other units' positions), from NameplateDistance 0.4.2 (MIT,
  its notice kept in the file). In combat a friendly unit gets only spell checks. A check that answered for a
  GUID reads its later plain nil as "out of range"; a thrown call or a secret answer tells nothing (#120).
- `Stakeout.lua`: the addon's core, in labelled sections (defaults and settings, target frame,
  detection, config GUI, events, slash commands). **Its main chunk is close to Lua 5.1's 200-local limit.**
  #99 hit it: one more top-level `local` and the file failed to load ("main function has more than 200 local
  variables"). Since then, moving code to `Customize.lua` and `ns.looks` freed some room: 11 more at v2.8.1, 7
  after #123 made #116's two tooltip helpers private again. Measure it, don't assume it: `"C:\Program Files (x86)\Lua\5.1\lua.exe"
  Tools/local-headroom.lua` compiles the file in memory (never runs it) with N extra top-level locals and prints
  the largest N that still compiles. Keep an ordinary helper a private `local` while there is room. A feature
  that would bring the room near 0 moves one cohesive section to its own file instead (as #98 did with
  `Customize.lua`), loaded in the TOC after what it needs, with the tests that cover it still passing.
  - **`ns.looks` (`L`, #98)** holds how a button looks: the layout constants, `BuildRegions`, `DressButton`,
    `PlaceButtons(list, layout, geometry, flags, container, buttons)`, `RowGeometry`, `LookButton`, `NoFace`,
    `FillTooltip`, the distance driver. The target frame's secure buttons and Customize.lua's plain preview
    buttons draw through the same functions. Group titles belong to their container and text is measured on
    a plain frame of its own, so nothing the preview does reaches the protected target frame.
  - **What the buttons show** (`showPortraits`, `showNames`, `showProgress`, `showLabels`, `showDistance`,
    `tip*`): placement reads the flags applied to the live frame (`L.applied`, written with placement, out
    of combat), never the saved ones. So a change in combat waits whole: the distance driver keeps updating
    a number still shown, and `CacheFace` paints no face until the portraits are on the live frame.
- `Customize.lua`: the Customize panel (#98), beside the settings window: the preview from fixed samples,
  the Layout, Button icon and Scale rows (built by `L.BuildFrameControls`), the part checkboxes, and where the
  panel goes (right, left, the window moved, or over its left column on a narrow screen).
- `Quests.lua`: quest targets (#24), **experimental and off by default** (`StakeoutDB.questTargets`,
  `/stakeout quests on`, or the settings window's "Quest targets" checkbox, #61). Reads the quest log, matches the units the core sees (its `ns.core` hooks) and hands
  the core up to 8 quest buttons (`ns.quests.ButtonSpecs`). Objective NPCs, item droppers and turn-in NPCs
  come from a data provider, `ns.questData`, whose interface the file documents. Without one it is a reduced
  subset: a mob you see whose name is literally in an unfinished kill objective gets a button, nothing else (no
  turn-ins, no droppers; "other quest units", `questOther`, is opt-in). The NEAR tier is the player's distance to
  a known spawn (the provider's `Spawns`), for turn-in and "talk to" NPCs only: near within 80 yd, until 100 yd.
  Hunt mode (`questHunt`, `/stakeout quests hunt on`, #81, opt-in) adds a lowest tier, HUNT: a kill or dropper an
  unfinished objective wants, with a known spawn within NEAR's 80 yd (until 100 yd), before it's seen, nearest first.
  It only fills the slots the others leave. Map-wide (v2.6.0) filled every slot with mobs a click couldn't reach; the
  radius is the friendly reach measured in `range` (§12), since a hostile's with no plate is still unmeasured.
  Mobs get no NEAR: reaching a live hostile with no plate is unmeasured (FOREVER-PROBE.md §12, `hostile`).
  - **Matching:** a plain GUID's NPC ID decides over the name. A same-name creature with another ID is not the
    member (#112), in `Match` as in the tick's `Shows`; only an unreadable GUID falls back to the name. A member's
    new name with no tier change (a plate named after "Unknown") still refreshes its button and macros (#111).
  - **The log:** on Forever (71309) a collapsed header hides nothing: `GetInfo` lists every quest, so the read is
    whole (FOREVER-PROBE.md §12, `headers`), and the addon never opens or closes a header. A read short of the
    log's count is still kept as partial (#45): a quest the last read had is read again by ID, and no mute is
    pruned. Opening the headers for a read (#115) was written and dropped: it can't run on this client, and a
    shortfall it can't fix would have opened the player's headers for nothing.
  - **The cap of eight** (`Select`): in a round, an objective a pick already serves (a target it shares) takes no
    slot of its own (#119).
- `QuestieData.lua`: the provider (#68), from `LibQuestieDB` when it's loaded and `RequireContract(4)` holds;
  nothing is set otherwise. Objectives in Questie's own order (`QuestieDB.lua`'s `ObjectiveData`: groups in
  order, `ObjectiveFirst` inserted at the front one at a time), unit objectives only. Spawns through ZoneDB's
  `areaIdToUiMapId` (+ `Override`) strings, parsed as data with the probe's strict parser; coordinates as stored,
  **never `EraToForever`** (§12, `mulgore`). One rebuild when `Questie.API.isReady` turns true.
- `tests/`: Lua 5.1 unit tests, no game client. `pwsh tests/run.ps1`. The test scaffolding is WowTestKit
  (`C:\Projects\WoW\WowTestKit`; its README is the reference) at the commit and client build `tests\kit.pin`
  names. `tests\run.ps1` puts that commit in `%LOCALAPPDATA%\WowTestKit\<sha>` and hands off to the kit's
  runner; CI fetches it with `tests\fetch_kit.sh`. `tests\kit.lua`, `kit.ps1` and `fetch_kit.sh` are the kit's
  bootstrap copies: never edit them here. A kit need is an issue on the kit, worked around in
  `tests\wow_stubs.lua` with a `-- WowTestKit #N:` comment meanwhile. `tests\run.ps1 -KitDev` runs against the
  `..\WowTestKit` working copy instead of the pin.
- `Tools/deploy.ps1`: deploys to the local Forever AddOns folder, with LibGlass at its `.pkgmeta` pin (#105;
  `-SiblingLibs` for the sibling checkout). `-Probe` / `-ProbeOnly` add the probe, through ForeverProbe's
  `deploy.ps1 -Module`, which checks and lints it (#100).
- `Tools/StakeoutProbe/`: the in-game probe, a ForeverProbe module (`/fp so`, never packaged). It measures what quest
  targeting relies on (#25); `docs/FOREVER-PROBE.md` lists its procedures. Its tests run locally only (CI sets
  `FOREVERPROBE_OPTIONAL=1`). The older `/soprobe` that measured sections 1-11 is in git history.
- `docs/FOREVER-PROBE.md`: what was measured on the live client, and how.
- `.github/workflows/package-check.yml`: syntax check, tests, a dry-run package, the zip allowlist and the release
  files on every PR; on a tag, publishes that zip to GitHub and Wago (see Releasing).
- `tests/release_files.sh`: the tag's notes and `release.json` (RELEASING.md's template, unchanged).
- `.pkgmeta`, `README.md`, `CHANGELOG.md`: packaging and user-facing material.

One embedded library, no build step. LibGlass-1.0 comes in through `.pkgmeta` externals, pinned to a tag
(r9 or later: `Glass.Reflect`). `Libs/` is gitignored; the tests and `Tools/deploy.ps1` read the library
from a checkout: the tests from `$LIBGLASS`, else `..\LibGlass`; the deploy from a clean cached copy at the
pin (the shared `Use-LibAt.ps1`; a `$LIBGLASS` set on purpose still wins, `-SiblingLibs` takes `..\LibGlass`).
CI fetches the pinned tag (`tests/fetch_libglass.sh`) and checks the zip holds exactly the addon and the
library's shipped files. Bump the pin only in a release
made anyway.

The glass on the target frame is textures and plain child frames that never take the mouse, built out of
combat (the frame's at `ADDON_LOADED`, a button's when `ApplyAttributes` makes it) and never re-anchored,
re-levelled or resized afterwards. Keep it that way: the frame is protected once it has a secure button.

## What the Client Allows (measured, build 1.60.1.70450)

Details and raw captures are in `docs/FOREVER-PROBE.md`. Don't re-derive these. Each finding keeps the build it
was measured on. The API diffs from 70450 to 70959 touched nothing Stakeout uses (#75); 70790 (#65) was also
confirmed by use.

**A new client build (#85, the root `CLAUDE.md` rule):**
- **The same Interface** (`GetBuildInfo()`'s 4th value): the dump is diffed centrally, and this repo gets an issue
  only if it uses a name the diff removed or changed. Verify that name; nothing else is re-measured or bumped.
- **An Interface bump:** the full check. Run `/fp steps so core` (`Tools/StakeoutProbe`) to re-check the buttons,
  and restore the old probe from history (see `docs/FOREVER-PROBE.md`) for anything deeper.

The addon records and announces no build: no login note, nothing in SavedVariables. The client already flags an
out-of-date `## Interface:`. `StakeoutDB.lastBuild`, written before #85, stays in players' files, unread (the owner's
decision on #85: no cleanup code). Never reuse the name `lastBuild` for something else.

- **No proximity scanning.** `TargetUnit(name, true)` raises `ADDON_ACTION_FORBIDDEN` (`"UNKNOWN()"`) on
  *every* call, for names that don't exist too, so it can't detect anything. RXPGuides disables it on Forever
  for the same reason. Don't bring it back.
- **No addon-placed raid marks.** `SetRaidTarget` from addon code is forbidden. Marking happens through the
  player's click on a secure button: the left-click macro ends with `/tm [exists,nodead] !<index>` (`!` keeps the mark on a
  second click; plain `/tm N` toggles it off, §12 `range`), and the right-click macro only targets (#70). Keep the
  `[exists,nodead]`: without it `/tm` calls `SetRaidTarget` on a corpse or on no target whenever the click finds no
  live unit, and spam-clicking showed "You can't do that right now" where RestedXP, which stays on the corpse,
  didn't.
- **Corpses (#95):** a mob button's macro has `/cleartarget [dead]` only with **Skip dead mobs** (`skipDead`, off by
  default). By default a click with only corpses in reach targets one, unmarked, so the player sees they're in the
  right place; with a live one in reach `/targetexact` takes that one anyway (FOREVER-PROBE.md `corpse`). NPC
  buttons never have the line.
- **No combat log.** Registering `COMBAT_LOG_EVENT_UNFILTERED` is forbidden (returns `false` and raises a
  forbidden action), and there is no reader. Deaths come from the **`UNIT_DIED`** event (payload: GUID).
  A detection holds the GUIDs it saw, and each plate token the GUID it shows now: the sweep moves a token reused
  by a same-name spawn to the new GUID (`true` when unreadable), so the old one's late death can't take the plate
  (#114, as Quests.lua's tick does). `UnitDied` re-reads a token held by the dead GUID before unlinking it, for a
  switch the sweep hasn't seen yet, and a death that takes the last plate ends the detection as a plate removal
  does, unless the target or mouseover shows one (Codex on #127). Once a detection ends, its GUIDs stay only for its quiet (`quietGuids`): a
  late death of one re-arms at once, an older spawn's can't cut a newer detection's quiet (#113).
- **SavedVariables load back since 70009** (PORTING-TBC-TO-FOREVER.md; on earlier builds they were written but
  never read, per-character included). `svLoadCheck` still checks it at every login. Its absence is a
  character's first login as much as a failed load, so the settings notice says only that no settings were found
  and offers the macro backup, never a client bug (#118); the macro backup keeps the list. Test persistence only with a **full client exit**,
  never `/reload`, and never by reading the SV file.
- **`PlaySoundFile` refuses built-in game-file paths.** Use SoundKit IDs or FileDataIDs; paths into other
  addons' folders (DBM-Core) still work.
- **Plates appear at about 40 yd**, whatever `nameplateMaxDistance` says (its default is 45; 100 changed nothing:
  FOREVER-PROBE.md §7). Stakeout doesn't touch it. Beyond that, only the target and the mouseover detect.
- All the UI templates the config uses exist (`UIDropDownMenuTemplate`, `OptionsSliderTemplate`, …).

## WoW API And Lua Rules

- Target the **Retail/Mainline** API. Keep `## Interface: 16001`. The format is `%d%02d%02d`;
  `11601` is a transposed-digit bug you'll see in the wild.
- Evidence for what exists is the build-matched `C:/Projects/WoW/References/Forever/api/forever-api-<version>.<build>.md`, or `/api search <name>` in game.
  Evidence for how something *behaves* is `docs/FOREVER-PROBE.md`. The dump lists things that are nil at runtime
  (`C_CombatLogInternal.GetCurrentEventInfo`).
- **Unit names and GUIDs may be secret values.** A secret throws when it's compared or truth-tested, not only
  when it's read. Read *and* compare inside one `pcall`, and treat a secret as "no name", never as "not on the list".
- `RegisterEvent` throws on an unknown event, and a `false` return is also a refusal. Register through the
  addon's reporting wrapper, never bare.
- Don't write version ladders (`select(4, GetBuildInfo()) > 40000 and …`). 16001 lands in the "Classic" bucket by
  accident. Write the Forever value explicitly.
- `ReloadUI()` is protected; use the `/reload` slash command. Errors are off by default
  (`/console scriptErrors 1`) and stop being delivered after 100 in a session.
- Lua 5.1. `0` is truthy, so `x or default` doesn't guard a numeric that can be 0.

## Secure UI Rules

- The target frame parents `SecureActionButtonTemplate` buttons, which makes it **protected**. In combat,
  don't show, hide, move, resize or re-anchor it, don't start a drag on it, and don't `SetAttribute` its buttons. Defer to
  `PLAYER_REGEN_ENABLED`.
- Buttons register **both** mouse edges (`RegisterForClicks("AnyUp", "AnyDown")`). The client's secure
  handler acts on exactly one of them (`ActionButtonUseKeyDown`). Never set `typerelease`, because that double-fires.
- Secure snippets (`SecureHandler*`, `_onstate-*`, state drivers) were broken on early builds and work since
  70425, in combat too (PORTING-TBC-TO-FOREVER.md, "Secure click-casting works"). Stakeout uses none; a design
  that needs one may, after checking it on the current build.
- **Layouts (#88).** Icons, List and List, two columns are the same secure buttons, placed and dressed
  differently. `ApplyAttributes` writes attributes only when the layout's `Signature` changes;
  `PlaceButtons`/`DressButton` set sizes, anchors and regions, and run on a new signature, a new layout or rows
  that must grow. A layout switch alone writes no attribute. All of it is out of combat (`RefreshTargetFrame`
  defers it). In combat only region `Show`/`Hide` and texture changes happen, which the client allows on a
  protected frame's regions (70959): the target outline (`UpdateTargetRing`, on `PLAYER_TARGET_CHANGED`,
  `UNIT_DIED` and the target's `UNIT_NAME_UPDATE`) and a face first seen mid-fight (`CacheFace`, which also
  hides the row's placeholder). `PutPortrait`/`TakePortrait` reparent, so they stay out of combat.
- **Unseen watch buttons (#134, `watchUnseen`, off by default).** `DesiredButtons` adds every watched name with no
  detection to group 1, as a hunt entry with the same macros. One button per folded name, always the watch one:
  `IsWatchDisplayed` counts unseen names too, so a quest's button for one stays away (Codex on #135: handing over
  at the sighting moved the button). In Icons an unseen one's picture is grey and dark (`L.MarkUnseen`), and seen or
  not updates in combat too (region changes only). Group 1 is sorted by folded name, seen or not, so a button never moves when
  its NPC is found (a second click would hit another name). No cap: the list is the player's, and `FitScale` fits it.
- **Quest alerts (#94): Shift+right-click.**
  - **No secure action.** With Shift held, the secure handler looks up `shift-type2`, `*type2`, `shift-type*`,
    `*type*`, then `type`: never `type2`. So a quest button's Shift+right-click ran the LEFT macro (target and
    mark). `ApplyAttributes` sets `shift-type2 = ""` (`ATTRIBUTE_NOOP`) on quest buttons and clears it on watch
    buttons; `quest` is in the `Signature`.
  - **The toggle** is a `PostClick` set once in `NewButton`. It acts only on the edge the secure action runs on:
    `down == SecureActionButton_ShouldUseOnKeyDown(self)`. The template passes no `isSecureAction`, so mouse
    clicks follow `ActionButtonUseKeyDown`: down at 1, up at 0 (measured, GlassActionBars FOREVER-PROBE.md
    session 9, 70938). It acts on Shift alone, the set the no-op covers. A Shift pressed or released between the
    edges then gives a target or a toggle, never both.
  - **In combat** the toggle is a Lua flag plus the bell's region `Show`/`Hide`, so it works there too.
  - **The trigger and records** are Quests.lua's Alerts section: presence is a nameplate token only; the
    watch list's `REARM` quiet applies; the death of the GUID whose plate went last re-arms it. A record
    follows a member through a new spelling and merges with one it comes to overlap.

## Settings

Every write to `StakeoutDB` goes through the settings write path in `Stakeout.lua` (one function,
so a migration lands in one place). SavedVariables load back since 70009. `svLoadCheck` is written every
session and never defaulted; it is how the addon notices a session that started with no saved settings (the
settings notice, which can't tell a first login from a failed load, #118). Don't add it to the defaults.

The watch list can also be backed up in character macros ("Stakeout List", "Stakeout List 2"/"3"), which
survive a restart whatever happens to SavedVariables (#2, #5; before 70009 they were the only thing that did).
Whether the macro exists *is* that setting, so it survives a session whose settings failed to load, and it's
never stored in `StakeoutDB`. Macros are written only in the macro section of `Stakeout.lua`, and never in combat (deferred to
`PLAYER_REGEN_ENABLED`).

**Ownership is the `#stakeout` first line**, never the name or a `/stakeout add` body: players paste export lines into
macros of their own, and two macros can share a name (measured). Character macros are scanned one by one
(`GetNumMacros`/`GetMacroInfo`), never trusted to `GetMacroIndexByName`, which returns only one match. A macro
without the marker, or an account macro, is never edited or deleted. The marker must stay a `#` line: those are
ignored when a macro runs, while any other text line would be said in chat.
**One line per name (#124).** `ListableName` (`MacroSafeName`, plus no `;`, the add line's separator) is the one rule
for a watch-list name: `AddNames` refuses one that fails it, alone, and the macro restore and `ExportLines` skip
it. A saved list from before keeps such an entry, but it never reaches a backup body or an export line.

The list is restored at `PLAYER_LOGIN`, then at each `UPDATE_MACROS` until Stakeout's macro has been found, or
the macros are known to be loaded without it (an early update can come before macros load). After that the event is
unregistered: later ones echo Stakeout's own writes, and a restore then could bring back a name removed in combat,
whose write is still pending. A restore writes the merged list back (names added before it are kept).
**No macro is written before the client has loaded the macros** (it reports some, or 15 s pass for a player with
none). A `/stakeout macro on` before then waits: a macro created early would be a twin of the real one, and
folding twins later can bring back names the player removed. A `macro off` waits too, and the last of the two
wins. The login settings notice waits for the same moment.
**Edits made before the macro is read come after it (#110).** The saved list is there first, and the macro, when it
arrives, holds the list as it was at login. So the merge skips a name removed in the meantime (folded, #86) and
every name after a clear (`early` in Stakeout.lua); an add is already in the list. After a `macro off`, an arriving
macro's names are still merged, but it is deleted rather than adopted, once out of combat. Those edits filter
the automatic login restore only: a backup the player adopts with `macro on` is merged whole, even after a clear
(Codex on #125: it would otherwise be rewritten empty). A waiting `macro on` runs after the login restore, so it
never needs the filter.

## Workflow

Work is tracked on GitHub (`Spotnick2/Stakeout`) and lands through pull requests.

1. **Open an issue first**, with enough context to review against.
2. **Branch** off `main`. Never commit to `main` directly.
3. **Open a PR** referencing the issue (`Closes #N`). `package-check` runs on every PR.
4. **Review before merge** with `$wow-addon-review`, posted on the PR. Fix, then post a follow-up.
5. Squash-merge, then delete the branch.

Commit messages: a short imperative subject; a body only if it adds something; end with the model's
`Co-Authored-By:` trailer.

## Releasing

A tag publishes three times, following `C:/Projects/WoW/References/Docs/RELEASING.md` (#23):
- **CurseForge** (project `1508654`) builds its own file from the repository **webhook**, and publishes
  `CHANGELOG.md` as the release notes.
- **GitHub:** the tag's CI run (`package-check.yml`, job `release`) publishes the zip `check` built and checked,
  with `release.json` (what WowUp reads) and the tag's changelog section as the notes.
- **Wago Addons** (project `rNkgwjNa`, `## X-Wago-ID` in the TOC; https://addons.wago.io/addons/rNkgwjNa): job
  `wago` uploads the same zip with the same notes, for game version 1.60.1. It uses the `WAGO_API_TOKEN` repo
  secret. If Wago doesn't list a new client's patch yet, the job fails on purpose: publish again later.

No CurseForge key lives in the repo, and the packager never uploads from CI: `check` runs it with `-d`, and
`release` and `wago` publish `check`'s artifacts, never a second build. `tests/release_files.sh` (the guide's
template, unchanged) writes the notes and `release.json` on every run, so a broken heading fails on the PR.

1. Add a `## vX.Y.Z - <date>` section at the top of `CHANGELOG.md`, written for players, not from the diff.
   Anything that resets or behaves differently after updating gets its own heading.
   A release tag (not an alpha or beta) also updates **both READMEs** in that prep PR (guide §3): `README.md` and
   `README.curseforge.md` (tracked since v2.8.1) describe what this release does and nothing it no
   longer does. Say in the PR whether `README.curseforge.md` changed: the owner pastes it into CurseForge and Wago
   after the release (§4).
2. Merge it, wait for `main`'s run, **then** tag: `git tag -a vX.Y.Z -m "Stakeout X.Y.Z: <one line>"` and
   `git push origin vX.Y.Z`. A tag without its changelog section fails `check`, and so publishes nothing on
   GitHub or Wago, while CurseForge would still build it with the previous notes.
3. The tag name picks the channel: `alpha` → Alpha (a GitHub pre-release), `beta` → Beta, anything else →
   Release. Almost nobody opts into Alpha or Beta, so ship a Release unless the build should be held back. The
   *game* being in beta is not a reason; say that in the notes. An alpha may go out before its version's
   section: it falls back to `## vX.Y.Z`, then to `## Unreleased`.
4. Watch the tag's run (`gh run list --event push --limit 5`, then `gh run watch <id> --exit-status`): `check`,
   `release` and `wago` green.
5. Check the guide's §4: CurseForge's own zip against `check`'s allowlist (only `Stakeout/Stakeout.toc`, the Lua
   it lists, and `Libs/LibGlass-1.0`'s shipped files), `release.json` downloadable without logging in, and the
   version under the right channel on Wago.

**Publishing a tag again** where a target failed: Actions > Package check > Run workflow, from `main`, with the
tag and `publish: github|wago|both`.

## Validation

Offline, on every change:

```powershell
pwsh tests\run.ps1        # luac -p + all unit tests (Lua 5.1)
```

In game:

```powershell
pwsh Tools\deploy.ps1            # refuses a TOC that isn't 16001
```
```
/console scriptErrors 1
/reload
```

- AddOn list: enabled **and not flagged out of date** (this client doesn't hard-block a wrong interface
  number, so "it loaded" proves nothing).
- Add a nearby NPC → nameplate detection, alert, button. Left-click targets and marks it; right-click only targets. Test in and out of combat.
- Kill it → its button clears. Two NPCs with the same name → the button stays until both are dead.
- Combat: no Lua errors, and the frame isn't touched until combat ends.
