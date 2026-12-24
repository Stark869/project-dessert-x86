# Dessert Game Bar: design

Date: 2026-12-20. Status: approved by the owner on 2026-12-20.
"(call)" marks a decision the builder made, not the owner.

## Intent

One app for Project Dessert x86 that puts a small bar over the app in front. In a normal app it shows hardware readings and a screenshot
button. In a game it adds custom game keys: keyboard, mouse and gamepad become touches, so touch-only games can be played on a laptop.
It is based on Dessert Bar (readings on the desktop) and CapivaOS's PcKeyMapper (game keys), and looks like Dessert Toolbox.

## What the owner decided

- The name is Dessert Game Bar.
- With the bar on, it appears over every app by default. A filter can limit it to chosen apps.
- Normal app: readings and screenshot only.
- Game: both (readings, screenshot and key mapper), or only the key mapper. The choice is in Settings.
- Same design as Dessert Toolbox.
- Approach A: start from PcKeyMapper and add the bar.

## Goals

1. The right bar appears by itself when an app comes to the front, and goes when the app leaves.
2. A game can be mapped from the bar, over the running game, and its layout comes back next time.
3. The bar never blocks the game: it takes no keyboard focus, can be dragged, and can be folded to a small button.

## Not in the first version

- FPS counter, recording, fan or power control.
- Hiding the keyboard and mouse from a game ("Hide keyboard and mouse"): it needs changes inside Android. The switch is removed.
- Games on a second display (PcKeyMapper handles the main display only). Normal bar likewise (call).
- Helping a game's anti-cheat not notice. The app says that some online games may ban mapped input.

## Would make it a failure

- Any app other than ours can send touches through the root-side helper.
- A crash leaves a finger pressed, the mouse captured or the keyboard dead.
- The bar shows invented readings. A reading that is not available shows a dash, as in Dessert Bar.

## Behaviour

### Which bar appears

| App in front | Filter: all apps (default) | Filter: only chosen apps |
|---|---|---|
| Normal app | Readings + screenshot | The same if chosen, else nothing |
| Game | Full bar, or keys only | The same if chosen, else nothing |
| Desktop, lock screen, screen off, Game Bar itself | Nothing | Nothing |

- Master switch off: no bar and no key mapping anywhere.
- An app is a game if Android lists it in the game category. Each app can be set to Automatic, Game or Normal (call).
- An app that is filtered out gets no key mapping either (call).
- Game setting: "Everything" (default, call) or "Game keys only".

### The bar

    Normal app      ( ::  CPU 61C  23%  RAM 48%  |  [screenshot]  [fold] )
    Game, all       ( ::  CPU 61C  23%  RAM 48%  |  [screenshot]  [keys on] [edit]  [fold] )
    Game, keys only ( ::  [keys on] [edit]  [fold] )
    Folded          ( :: )

- A floating strip over the app, not in the status bar, because full-screen games hide the status bar (call). It starts at the top
  centre of the window and can be dragged by its handle. Position and folded state are remembered per app (call).
- Readings: Dessert Bar's set, each can be turned on or off. Default: CPU temperature, CPU load, RAM (call). Interval 3 s by default.
  They are read only while a bar that shows them is on screen. Dessert Bar's optional root fallback stays, off by default.
- Screenshot: the bar hides, Android's own screenshot action runs, the bar returns. The picture goes where Android's screenshots go.
- Keys on/off pauses the mapping. Edit opens the layout editor over the game. Ctrl+Shift+K and Ctrl+Shift+M still work.
- While the mouse is aiming, the bar lets clicks through to the game.

### Game keys

PcKeyMapper's engine, editor, profiles and controls are kept: tap, joystick, aim, scroll, swipe, pinch, free look, skill, gamepad and
several layouts per game. A game without a profile gets no mapping until the owner makes one with Edit. Profile export and import stay.

### The app window

Toolbox look: its colours in light and dark (and "Use the system colors"), cards, badges, top app bar, and an own banner and icon.

1. Status: master switch, whether the accessibility service and the helper are running, and how to fix it if not.
2. Apps: all apps or only chosen ones; per app Automatic, Game or Normal.
3. In games: everything or game keys only.
4. Bar: which readings, interval, size.
5. Game keys: the list of games with a profile, shortcuts, key label strength, import and export.

English first (call). PcKeyMapper's other translations are dropped until the new text is translated.

## How it is built

### Parts

- `gamebar-app/`: the app, package `org.dessert86.gamebar`, Kotlin and Compose, Gradle like `linux/terminal-app`. Signed with the Dessert
  app key. Upstream's commit, licence and our changes are recorded in `gamebar-app/ORIGIN`.
- Accessibility service: sees which window is in front, receives keys and the mouse, and draws the bar, labels and editor.
- Bar rules: plain Kotlin with no Android in it (app, filter, game setting -> which bar), so it is tested on the host.
- Readings: Dessert Bar's monitor classes.
- Helper: the part that needs privileges (below).
- `usb/`: the APK in `usb/apps/` (installed by `apps_install.sh`), a helper start script, and its service in `hook.sh`.

### The helper

PcKeyMapper is signed with CapivaOS's platform key. We cannot sign for Google's system, so the calls that need it move to a small
process started by init:

- It runs as Android's `shell` user, not root. That user may already inject input, which is all this needs.
- It runs a class from our own APK. init (root) only starts it.
- It listens on a local socket and accepts one client: the installed `org.dessert86.gamebar`, checked by the caller's uid and the
  APK's signing certificate. Everyone else is disconnected.
- It takes a fixed list of requests: send touch frame, pass a mouse event on, mouse acceleration on/off, focused task, switch our own
  accessibility service on/off. It never runs commands.
- If the app disconnects or dies, it lifts every finger and restores the mouse.
- Config: `GAMEBAR=1` in `dessert.cfg` (0 = the helper is not started).

Without the helper the bar, readings and screenshot still work; game keys show "Game keys need the Dessert helper".

### Failure handling

- Helper stops: mapping stops, keys and mouse go back to the game, the bar says so, and the app reconnects.
- Error while handling a key: the key goes to the game.
- A screenshot Android refuses (protected content): Android's own message shows.

## Known limits

- The pointer may stay visible while aiming: CapivaOS patched Android to hide it. Another way is looked for during the build.
- Mouse capture and touch injection on Google's closed build are unproven until tested on the laptop. This is tested first, before
  the interface work.
- Readings that only root can read (for example CPU package power) show a dash unless the root fallback is on.

## Approaches considered

- **A. From PcKeyMapper, add the bar (chosen by the owner).** Full key mapper at once. The app is GPL-3.0.
- **B. From Dessert Bar, write our own key mapper.** Smaller, GPL avoidable, but far fewer controls at first.
- **C. Two apps.** Licences stay apart, but two things to set up and keep in step.

## Licences

- The app is GPL-3.0, with PcKeyMapper's LICENSE and origin kept.
- Dessert Bar's source has no licence of its own (only BentoBar's MIT notice). Building and trying it privately goes ahead. Before a
  push to the public repository or a release, the owner confirms they wrote it or have the author's permission; otherwise its classes
  are replaced by our own.

## Testing

- Host: bar rules, the mapping engine, profile files, the helper's message format and its refusal of other callers; a QEMU or host check
  of the `hook.sh` service in the style of the existing `tools/test_*.sh`.
- Laptop: touch injection and mouse capture first. Then bar in a normal app, game and filtered app; full screen; screenshot; mapping
  a game; killing the app and the helper with a key held; sleep and lock.

## Left to the builder

File layout inside `gamebar-app/`, socket message format, icon drawing, exact spacing, and how the bar moves away from the window edges.
