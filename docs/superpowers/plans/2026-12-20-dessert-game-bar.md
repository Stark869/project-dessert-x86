# Dessert Game Bar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to
> implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One Dessert app that floats a bar over the app in front: readings and screenshot in normal apps, custom game keys in games.

**Architecture:** PcKeyMapper (Kotlin, Compose, accessibility service) is imported and its platform-signed calls are replaced by a client
of a small helper process that runs as Android's `shell` user. Pure Kotlin rules decide which bar shows; a new overlay draws it.
Readings come from Dessert Bar's monitor classes.

**Tech Stack:** Kotlin 2.0.21, Compose BOM 2024.12.01, Android Gradle plugin 8.7.3, Gradle 8.11.1, JUnit 4.13.2, POSIX sh for `usb/`.

**Spec:** `docs/superpowers/specs/2026-12-20-dessert-game-bar-design.md`

## Global Constraints

- Application id `org.dessert86.gamebar`, label "Dessert Game Bar". minSdk 34, compileSdk and targetSdk 35.
- Upstream: github.com/mateusseiboth/android_packages_apps_PcKeyMapper at `07d7a1cefe2db6074ba1fdf062f236c1408a274a`, GPL-3.0. Its files keep
  the package `org.lineageos.pckeymapper`, so upstream fixes merge. New code goes in `org.dessert86.gamebar`.
- Build offline: `GRADLE_USER_HOME` and Gradle from `~/project-dessert-x86/build/capiva-deps`. No new dependency without asking.
- Signed with `~/.config/dessert86/linux-app.p12`; keys and passwords never in the repository.
- The helper runs as `shell`, never root, and never runs commands.
- A reading that is not available shows a dash. English text only.
- `usb/` rc blocks: explicit `seclabel`, no `$`.
- Nothing is pushed until the owner has answered whether Dessert Bar's code may be published.
- Each commit ends with the Co-Authored-By line of the model that made it. Hardware results get a dated line in `HANDOFF.md`.

## Review Focus

1. The app or helper dies while a key is held: no finger stays down and the mouse works again (Tasks 2, 3).
2. Another app connects to the helper's socket: it is disconnected before any request is read (Task 2).
3. Two windows side by side, or focus moving between them: the bar follows the focused window and never flickers (Tasks 4, 5).
4. The saved bar position lies outside a smaller window or screen: the bar is moved back inside (Task 5).
5. An app is uninstalled while it has a rule or profile: settings still open and the rule is ignored (Tasks 4, 6).

## Files

| Path | Responsibility |
|---|---|
| `gamebar-app/{build,settings}.gradle.kts`, `AndroidManifest.xml`, `build.sh`, `ORIGIN`, `LICENSE` | Build, manifest, origin |
| `gamebar-app/core/src/org/lineageos/pckeymapper/core/` | Upstream engine, unchanged |
| `gamebar-app/src/org/lineageos/pckeymapper/` | Upstream app, privileged calls replaced |
| `gamebar-app/core/src/org/dessert86/gamebar/core/` | New rules and helper protocol, no Android |
| `gamebar-app/src/org/dessert86/gamebar/helper/` | Helper process and its client |
| `gamebar-app/src/org/dessert86/gamebar/bar/` | Bar overlay, readings, screenshot |
| `gamebar-app/src/org/dessert86/gamebar/ui/` | App window and theme |
| `gamebar-app/src/de/dessertbar/monitor/` | Dessert Bar's monitor classes |
| `gamebar-app/core/tests/` | JVM tests |
| `usb/gamebar_prep.sh`, `usb/hook.sh`, `usb/dessert.cfg` | Helper start |
| `tools/test_gamebar.sh` | Shell test of the start |

---

### Task 1: The imported app builds and its engine is tested

**Files:** Create the build files above, the two upstream trees, `core/tests/org/lineageos/pckeymapper/core/EngineTest.kt`.

**Interfaces:**
- Produces: `sh gamebar-app/build.sh [--test]`. `--test` runs `testDebugUnitTest`; without it, it writes `usb/apps/dessert-gamebar.apk`.

- [ ] **Step 1:** Import upstream at the pinned commit with LICENSE; write `ORIGIN` (URL, commit, licence, list of our changes). Model the
  Gradle files on `linux/terminal-app`, and `build.sh` on `linux/build_app.sh`.
- [ ] **Step 2:** Write `EngineTest`: `tapPressAndRelease` (a tap on Q at 0.5, 0.5 gives DOWN then UP with the same pointer id);
  `joystickAndTapTogether` (W held, then Q: two pointers, distinct ids); `releaseAllLiftsEveryFinger` (after W and Q down, the last
  frame of `releaseAll()` is UP with one pointer); `profileRoundTrip` (`ProfileCodec.decode(encode(p)) == p`).
- [ ] **Step 3:** Run `sh gamebar-app/build.sh --test`. Expected: 4 tests pass. These pin upstream's behaviour, so they pass at once.
- [ ] **Step 4:** Make the app compile against the public SDK: move each hidden call behind the interface of Task 2, stubbed for now. Delete
  `InputHider` and the "Hide keyboard and mouse" switch; keep `hideInput` in the codec but always treat it as false.
- [ ] **Step 5:** Run `sh gamebar-app/build.sh`. Expected: `built .../usb/apps/dessert-gamebar.apk`. Commit.

### Task 2: The helper

**Files:** Create `core/.../core/HelperProtocol.kt`, `core/.../core/FingerGuard.kt`, `helper/HelperMain.kt`, `helper/HelperServer.kt`,
`helper/HelperClient.kt`, tests `HelperProtocolTest.kt`, `FingerGuardTest.kt`, `PeerCheckTest.kt`.

**Interfaces:**
- Produces, in core:
  - `sealed interface Request`: `Hello(version: Int)`, `Touch(action: TouchAction, pointerId: Int, points: List<TouchPoint>, displayId: Int)`
    (screen pixels), `ForwardMouse(event: ByteArray)`, `MouseScaling(enabled: Boolean, displayId: Int)`, `QueryFocus`, `SetService(on: Boolean)`
  - `sealed interface Reply`: `Welcome(version: Int)`, `Focus(task: FocusedTask?)`
  - `data class FocusedTask(val packageName: String, val taskId: Int, val displayId: Int, val left: Int, val top: Int, val right: Int, val bottom: Int)`
  - `object HelperProtocol { const val VERSION = 1; const val MAX_FRAME = 8192; const val SOCKET = "dessert86.gamebar"; fun write(out: OutputStream, message: Any); fun readRequest(input: InputStream): Request?; fun readReply(input: InputStream): Reply? }`
  - `class FingerGuard { fun onTouch(t: Request.Touch); fun cancel(): Request.Touch? }`
  - `fun isOurApp(peerUid: Int, ourAppId: Int?, sameSigner: Boolean): Boolean`
- Produces, in the app: `class HelperClient(context: Context)` with `val state: StateFlow<HelperState>` (`MISSING, CONNECTED, OLD_VERSION`),
  `fun send(request: Request)`, `fun requestFocus(onResult: (FocusedTask?) -> Unit)`, `val lastFocus: FocusedTask?`.

- [ ] **Step 1:** Write the failing tests: every request and reply survives write then read; a frame longer than `MAX_FRAME`, an unknown type and a
  cut-off stream return null; `FingerGuard.cancel()` returns the fingers still down and then null; `isOurApp` is true for uid 10123 and
  for user 10's uid 1010123 with app id 10123, false for another app id, a null app id, or a different signer.
- [ ] **Step 2:** Run `--test`. Expected: compile failure on the missing names.
- [ ] **Step 3:** Implement core: frames are u16 length, u8 type, then `DataOutputStream` fields.
- [ ] **Step 4:** Run `--test`. Expected: PASS.
- [ ] **Step 5:** Implement `HelperMain.main(args)` and `HelperServer`: a `LocalServerSocket`, one client at a time. Check the peer's uid with
  `getPeerCredentials()` and compare the installed package's signer with the APK the helper runs from, before reading. Hidden calls by
  reflection: `InputManagerGlobal.injectInputEvent`, `setMouseScalingEnabled`, `ActivityTaskManager.getTasks`. When a client goes away: inject
  `ACTION_CANCEL` for `FingerGuard.cancel()` and turn mouse scaling on. `SetService` changes only our own entry in
  `enabled_accessibility_services`, for the client's user.
- [ ] **Step 6:** Implement `HelperClient` (own thread, reconnects every 2 s) and route `TouchInjector`, `PointerControl`, `GameWindowTracker` and
  `ServiceEnabler` through it. No socket read on the main thread. Keep `HelperMain` in `proguard-rules.pro`.
- [ ] **Step 7:** Build, run `--test`, commit.

### Task 3: Proof on the laptop (gate: stop if this fails)

**Files:** Create `src/org/dessert86/gamebar/ProbeActivity.kt` (removed in Task 6).

- [ ] **Step 1:** Write the probe: a button starts the helper from our own APK through KernelSU (`su 2000 -c app_process ...`, so it has the same rights as
  the final service). A test area shows each touch it receives. Lines on screen and in `logcat -s GameBarProbe` report: helper uid, focused
  task, injected tap received, two fingers received, key events seen, mouse captured, pointer hidden, acceleration off.
- [ ] **Step 2:** Add two ways to hide the pointer and report each: a fully transparent `PointerIcon` on an overlay over the game, and
  `PointerIcon.TYPE_NULL` on it.
- [ ] **Step 3:** The owner installs the APK, allows root for it once, and runs the probe. Also: hold W and force-stop the app; the probe then shows whether
  the finger lifted.
- [ ] **Step 4:** Record the result in `HANDOFF.md`. Injection or mouse capture failing means stopping here and returning to the design. A pointer that
  stays visible does not stop the work. Commit.

### Task 4: Which bar shows

**Files:** Create `core/.../core/BarRules.kt`, `core/.../core/BarSettings.kt`, tests `BarRulesTest.kt`, `BarSettingsTest.kt`.

**Interfaces:**
- Produces:
  - `enum class AppKind { AUTO, GAME, NORMAL }`, `enum class GameMode { EVERYTHING, KEYS_ONLY }`, `enum class BarContent { NONE, NORMAL, GAME_ALL, GAME_KEYS }`
  - `data class BarSettings(val isOn: Boolean = false, val onlyChosen: Boolean = false, val chosen: Set<String> = emptySet(), val kinds: Map<String, AppKind> = emptyMap(), val gameMode: GameMode = EVERYTHING, val readings: Set<String> = setOf("temp","cpu","ram"), val intervalSeconds: Int = 3, val useRoot: Boolean = false, val systemColors: Boolean = false, val places: Map<String, BarPlace> = emptyMap())`
  - `data class BarPlace(val x: Float, val y: Float, val isFolded: Boolean)` (fractions of the window)
  - `data class FrontApp(val packageName: String, val isListedAsGame: Boolean)`
  - `fun contentFor(app: FrontApp?, s: BarSettings, isUsable: Boolean): BarContent`
  - `fun isMappingAllowed(app: FrontApp?, s: BarSettings): Boolean`
  - `object BarSettingsCodec { fun encode(s: BarSettings): String; fun decode(text: String): BarSettings }`

- [ ] **Step 1:** Write the failing tests, one per cell of the spec's table, plus: off gives NONE and no mapping; `isUsable = false` (locked or screen off)
  gives NONE; a game set to NORMAL gives NORMAL; a normal app set to GAME gives GAME_ALL; a filtered-out game gives no mapping; settings
  round-trip; broken or empty JSON gives the defaults; an interval of 0 or 99 becomes 1 or 15; rules for unknown packages are kept and
  do no harm.
- [ ] **Step 2:** Run `--test`. Expected: compile failure.
- [ ] **Step 3:** Implement with upstream's `MiniJson`.
- [ ] **Step 4:** Run `--test`. Expected: PASS. Commit.

### Task 5: The bar

**Files:** Create `bar/BarOverlay.kt`, `bar/BarController.kt`, `bar/Readings.kt`, `bar/ScreenshotAction.kt`, `core/.../core/BarGeometry.kt`,
`BarGeometryTest.kt`. Copy `HardwareMonitor`, `ClockMonitor`, `GpuMonitor`, the `*Math` classes and `MetricIcon` from Dessert Bar.
Modify `SessionController.kt`, `KeyMapperService.kt`.

**Interfaces:**
- Consumes: `contentFor`, `isMappingAllowed`, `BarSettings`, `HelperClient`.
- Produces: `fun clampBar(x: Float, y: Float, barW: Int, barH: Int, winW: Int, winH: Int): Pair<Int, Int>`;
  `class BarController(service: KeyMapperService)` with `fun onFront(window: GameWindow?)`, `fun onMappingState(isRunning: Boolean, isPaused: Boolean, isAiming: Boolean)`, `fun stop()`.
  `SessionController` gains `fun togglePauseFromBar()` and `fun openEditorFromBar()`.

- [ ] **Step 1:** Write the failing `BarGeometryTest`: the default place (0.5, 0) is top centre; 2.0 and -1.0 end at the edges; a bar wider than the window
  starts at 0; a place saved at 1920x1280 stays inside 800x600.
- [ ] **Step 2:** Implement `clampBar`; run `--test`. Expected: PASS.
- [ ] **Step 3:** Build the overlay with plain views, like upstream's overlays: `TYPE_ACCESSIBILITY_OVERLAY`, never focusable, not touchable while aiming.
  Contents per `BarContent` exactly as in the spec's sketches. Move one window rather than adding and removing it. Wait 150 ms before
  reacting to a focus change, so the bar does not flicker.
- [ ] **Step 4:** Without the helper, find the front window from the accessibility window list. Keys buttons then show "Game keys need the Dessert helper".
- [ ] **Step 5:** `Readings` samples on its own thread only while a bar with readings is visible. `ScreenshotAction` hides the bar, waits two frames, calls
  `performGlobalAction(GLOBAL_ACTION_TAKE_SCREENSHOT)` and shows the bar again after 1 s.
- [ ] **Step 6:** `SessionController` starts mapping only if `isMappingAllowed`. Build, run `--test`, commit.

### Task 6: The app window in Toolbox's look

**Files:** Create `ui/DessertTheme.kt`, `ui/HomeScreen.kt`, `ui/AppsScreen.kt`, `ui/GameKeysScreen.kt`, banner and icons in `res/`, and
`tools/banners/GameBarBanner.java` (the way `LinuxBanners.java` draws). Modify `MainActivity.kt`. Delete `ProbeActivity.kt`, upstream's
`KeyMapperScreen.kt` and `Theme.kt`, and the two translations.

**Interfaces:**
- Consumes: `BarSettings`, `KeyMapperStore`, `HelperClient.state`.
- Produces: `class BarSettingsStore(context: Context)` with `val settings: StateFlow<BarSettings>` and `fun update(change: (BarSettings) -> BarSettings)`.

- [ ] **Step 1:** `DessertTheme`: copy the light and dark hex values from `updater-app/.../ui/M3Theme.java`; "Use the system colors" switches to dynamic colours.
- [ ] **Step 2:** Home, in the spec's order: status with the master switch, In games, Bar, then links to Apps and Game keys. The status card names what is
  missing (accessibility service, helper) with one button that fixes it or opens the right settings page.
- [ ] **Step 3:** Apps: all or only chosen; a searchable list with a checkbox and Automatic, Game or Normal. Uninstalled packages are not listed.
- [ ] **Step 4:** Game keys: upstream's game cards, shortcuts, label strength, import and export in the new look, with this line on top: "Some online games may
  ban players who use mapped keys."
- [ ] **Step 5:** Turning the master switch on for the first time explains the accessibility service and what it sees before enabling it.
- [ ] **Step 6:** Build; check at 1920x1280 and in a 500 dp window, light and dark. Commit.

### Task 7: Shipping the helper with Dessert

**Files:** Create `usb/gamebar_prep.sh`, `tools/test_gamebar.sh`. Modify `usb/hook.sh` (next to `dessert_apps_rc`), `usb/dessert.cfg`, the file lists in
`usb/install.sh`, `tools/install_dualboot.sh`, `tools/deploy_stick.sh`, `tools/make_dessert86_image.sh` and the update publisher, and `README.md`.

**Interfaces:**
- Produces: `dessert_gamebar_rc()` setting `DESSERT_GAMEBAR_RC` and `DESSERT_GAMEBAR_START`; config `GAMEBAR=1`.

- [ ] **Step 1:** Write the failing `tools/test_gamebar.sh` in the style of `test_gps.sh`. It checks: no APK or `GAMEBAR=0` gives no service; otherwise two
  services, each with a `seclabel`, no `$`; the helper has `user shell` and `group shell`; prep leaves `helper.apk` mode 0644 in a root-owned
  0755 folder and replaces a changed one. Last line `GAMEBAR_TEST_PASS`.
- [ ] **Step 2:** Implement. Prep (root, oneshot) copies `apps/dessert-gamebar.apk` to `/data/dessert-gamebar/helper.apk` and starts the helper by a property.
  The helper runs `/system/bin/app_process -Djava.class.path=/data/dessert-gamebar/helper.apk /system/bin --nice-name=dessert_gamebar
  org.dessert86.gamebar.helper.HelperMain` as `shell`. It is not oneshot, so init restarts it. Code never comes from the installed copy, which
  another app could have replaced.
- [ ] **Step 3:** Run `sh tools/test_gamebar.sh`, `sh tools/test_build_lists.sh`, `sh tools/test_install_dirs.sh` and `sh -n` on the changed scripts.
  Expected: all pass. Commit.

### Task 8: Final check on the laptop

- [ ] **Step 1:** Run `sh tools/run_tests.sh` and `sh gamebar-app/build.sh --test`. Expected: all pass.
- [ ] **Step 2:** The owner checks: a normal app, a game and a filtered app; full screen; screenshot; mapping one game with WASD, a tap and aim; pause; the
  editor; sleep and lock; force-stopping the app with a key held; the helper restarting by itself.
- [ ] **Step 3:** Write the results in `HANDOFF.md`. Ask about Dessert Bar's code if still open, then push, open the pull request and merge it.
  Publishing a system update is a separate request.
