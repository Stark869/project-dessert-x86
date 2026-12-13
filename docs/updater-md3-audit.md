# MD3 Compliance Audit Report: Project Dessert x86 Updater

Target: `updater-app/` (MainActivity, SettingsActivity, BootOptions, `ui/M3.java`, `ui/M3Theme.java`), including the uncommitted M3 changes
Date: 2026-12-12
Platform: Android Views (no Compose; plain `android.jar`, targetSdk 35, minSdk 30)
Overall Score: **55/100**

Read from the source only. Not checked on the laptop.

**Status (2026-12-12): all recommended fixes below are made in the source** (edge-to-edge insets with a fixed top app bar that lifts
on scroll, Android 14 color roles, Updates card first, switch list items, icon buttons and Material icons, MD3 type scale, layout
motion, 48 dp targets, focus ring, live regions, primary tabs, 4 dp outlined text fields, 8 dp grid). The APK builds and
`tools/test_updater_core.sh` passes; not yet tried on the laptop. Also fixed: the manifest named a theme that does not exist
(`Theme.DeviceDefault.DayNight.NoActionBar`), now `res/values/styles.xml` `AppTheme`.

## Scores by Category
| Category       | Score | Status |
|----------------|-------|--------|
| Color tokens   | 5/10  | warn |
| Typography     | 6/10  | warn |
| Shape          | 7/10  | pass |
| Elevation      | 8/10  | pass |
| Components     | 6/10  | warn |
| Layout         | 5/10  | warn |
| Navigation     | 5/10  | warn |
| Motion         | 2/10  | fail |
| Accessibility  | 5/10  | warn |
| Theming        | 6/10  | warn |

## Critical Issues

1. **Content goes under the status bar and the taskbar (likely on the laptop).** The app targets API 35, so Android 15+ draws it
   edge to edge. The uncommitted manifest change (`AndroidManifest.xml:26`, `DayNight.NoActionBar`) removes the action bar, and the
   action bar was what kept content below the status bar. Nothing handles insets (no `setOnApplyWindowInsetsListener` or `fitsSystemWindows`),
   so the banner starts under the status bar and the last card ends under the taskbar. `setStatusBarColor`/`setNavigationBarColor`
   (`M3Theme.java:28-29`) do nothing for an app that targets 35. **Fix:** pad the scroll content by `WindowInsets.Type.systemBars()`
   (top and bottom) in both activities, and drop the bar-color calls (keep the light/dark bar icon setting).
2. **No motion at all** (`Motion 2/10`). Cards, notes, buttons and progress snap in and out with `GONE`/`VISIBLE`. **Fix:** a
   `LayoutTransition` on each card and button row (emphasized-decelerate 400 ms in, emphasized-accelerate 200 ms out) is a few lines.

## Warnings

**Color tokens: the surface roles use the wrong tones** (`M3Theme.java:50-108`). Android's `system_neutral1_*` steps are fixed tones
(`_50` = 95, `_100` = 90, `_200` = 80, `_700` = 30, `_800` = 20, `_900` = 10). MD3 needs tones in between:

| Role | MD3 light / dark | Used now, light / dark |
|------|------------------|------------------------|
| surface | 98 / 6 | 95 / 10 |
| surfaceContainerLow | 96 / 10 | 95 / 10 (same as surface) |
| surfaceContainer (cards) | 94 / 12 | 90 / **20** |
| surfaceContainerHigh (notes, inputs, dialogs) | 92 / 17 | **80** / **30** |
| surfaceContainerHighest | 90 / 22 | 80 / 30 |
| outlineVariant | 80 / 30 | 80 / 30 |

So dark-mode cards are much lighter than MD3, the "What's new" box and dialogs are heavy grey, and on `surfaceContainerHigh`
the 1 dp `outlineVariant` border is the same tone as the fill (invisible). The hex fallbacks are near the right tones, so the app looks
different with and without dynamic color. **Fix:** on API 34+ read the real roles (`android.R.color.system_surface_container_high_light`,
`..._dark`, `system_on_surface_variant_*`, `system_outline_variant_*`; all present in the SDK's android-35 jar); for API 31-33 blend
neighbouring palette steps. This also gives the user's contrast setting (Android 14+) for free.

**Typography** (`M3.java:445-498`)
- `headline` is 26 sp `sans-serif-medium` + `BOLD` (synthetic bold on medium). MD3 headlineSmall/Medium is 24/28 sp, weight 400.
- `titleLarge` is 20 sp medium; MD3 is 22 sp regular.
- `eyebrow` ("DESSERT X86 UPDATES", "THIS LAPTOP", ...) is an all-caps overline, which is MD2; MD3 dropped it. Use labelLarge/titleSmall in
  `primary`, sentence case, or remove (each card already has a title).
- Line height is `setLineSpacing(2dp, 1.15)`; MD3 uses fixed line heights (bodyMedium 20 sp, bodySmall 16 sp): `setLineHeight` (API 28).
- One-off `setTextSize(14/15/22)` overrides at `MainActivity.java:120,291`, `SettingsActivity.java:157,280`, `M3.java:338,408`,
  `BootOptions.java:227`: add `titleSmall` / `headlineSmall` helpers instead.

**Shape**
- Text fields have a 12 dp radius on all corners (`M3.java:289`, `SettingsActivity.java:206`, `BootOptions.java:248`). MD3 outlined field = 4 dp.
- Button radius is fixed (20/22 dp) instead of half the height, so a two-line label gives a non-pill button. Filled is 42 dp tall, the
  others 40 dp (`M3.java:155`).

**Components**
- Settings and Boot options use `CheckBox` for on/off preferences (`SettingsActivity.java:278`, `:155`, `BootOptions.java:225`).
  MD3 settings lists use a switch in a list item; `M3.switchTile` already exists and is unused.
- No icons: "← Back", "Settings" as text buttons, "⚠", "✓", "•" as text. MD3 uses icon buttons and Material Symbols (vector drawables).
- Text fields have a hint but no label (report box, update source).
- "General / Experimental" uses a segmented button as tabs (`M3.java:531`). MD3: primary tabs switch views; segmented buttons pick options.
- Indeterminate `reportBar` (`MainActivity.java:244-245`) draws the platform's indeterminate drawable, not the themed one.
- Disabled buttons fade the whole view to 38 % (`M3.java:138`). Close enough; MD3 is onSurface 12 % container, 38 % label.

**Layout**
- Side gutter is doubled on phones: scaffold margin 16 dp + root padding 16 dp = 32 dp (`M3.java:91`, `MainActivity.java:74`). MD3 compact = 16 dp.
- Off-grid spacing: 6, 10, 14, 18, 22 dp throughout. Use 4/8/12/16/24.
- Two columns on wide windows put **This laptop** left and **Updates** right (`MainActivity.java:334`). The main task (Updates) should be
  first: top-left, and first for keyboard and TalkBack order.

**Navigation**
- No top app bar. Settings opens from a tonal text button; Settings goes back with a "← Back" tonal button. MD3: a small top app bar
  with a back icon button (navigation icon) and a settings icon button (action).

**Accessibility**
- Buttons are 40-42 dp tall; MD3 touch target is 48 dp (matters on the touchscreen).
- Status changes are silent for TalkBack: set `accessibilityLiveRegion = polite` on the status title, badges, progress and report status.
- Tabs don't expose the selected state (`setSelected`) or a tab role.
- No visible keyboard focus indicator on the custom buttons beyond the ripple highlight (it's a laptop: Tab navigation matters).
- `setTextIsSelectable` on most body text adds a Tab stop to each one.

**Theming**
- `SettingsActivity` never calls `M3Theme.applyWindowTheme`, so its bar icons don't follow light/dark like the main screen.

## Passing
- **Elevation (8):** tonal surfaces, no shadows anywhere.
- **Shape (7):** consistent rounding, pill buttons, 28 dp dialogs.
- Dynamic color from the wallpaper with light/dark, and the right `onX`-on-`X` pairings for buttons and badges.
- Button variants are used correctly (one filled primary action per card, tonal secondary, outlined tertiary, error-container for removal).
- `buttonRow` wraps long labels instead of clipping; breakpoints at 600 and 840 dp match the window size classes.
- Text in sp; the banner is hidden from TalkBack.

## Recommended Fixes (Priority Order)
1. Window insets in both activities (critical, from the uncommitted NoActionBar change).
2. Surface tones from the API 34 role colors (most visible change, especially in dark mode).
3. Updates card first in the two-column layout.
4. Switch tiles instead of checkboxes in Settings and Boot options.
5. Top app bar with icon buttons (back, settings); Material Symbols for ⚠ / ✓.
6. Type scale: headline 24 regular, titleLarge 22, line heights, drop the all-caps eyebrows.
7. `LayoutTransition` on cards and button rows.
8. 48 dp touch targets, live regions, tab selected state, text-field radius 4 dp, 8 dp spacing grid.
