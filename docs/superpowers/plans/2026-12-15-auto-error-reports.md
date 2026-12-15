# Automatic Error Reports Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Crashes, kernel oopses and failed boots on any device running Project Dessert x86 reach the maintainer as encrypted reports in a private GitHub repo, after a one-time OK from the device owner.

**Architecture:** The root service (`usb/sysupdate.sh`) finds errors in the boot logs and prints one line per error with a signature. Dessert Toolbox picks one new error per run, collects and encrypts the existing bug report, and POSTs it to a Cloudflare Worker. The Worker (holding the only secret, a GitHub token) stores the file as a release asset in `Stark869/dessert-reports` and opens or comments on one issue per signature. `tools/fetch_reports.sh` downloads and decrypts them.

**Tech Stack:** POSIX sh under the stick's busybox, Java 8 (no Gradle; `updater-app/build.sh`), Cloudflare Workers (ES modules, KV), Node 26 for Worker tests (`/mnt/c/Program Files/nodejs/node.exe`, paths via `wslpath -w`), `gh` CLI.

**Spec:** `docs/superpowers/specs/2026-12-15-auto-error-reports-design.md`

**Work in:** `~/project-dessert-x86`, branch `auto-error-reports` (another session may use this checkout: check the branch before each commit).

## Global Constraints

- No secret (token, private key) in the repo or in a build. The only secret is the Worker's `GITHUB_TOKEN`.
- Nothing is sent before the owner says yes (`auto_reports` pref unset = no). Only boots from the consent boot on are scanned.
- Only our processes are reported: native crashes with `uid` < 10000 or an executable under `/system/ /system_ext/ /product/ /vendor/ /apex/`; Java crashes of `system_server`, `com.android.*`, `com.google.*`, `android.*`, `org.dessert86.*`, or a package whose every `pm path` line is under those partitions. Others are skipped entirely.
- Titles are built only from fixed parts (kind, process, exception class / signal, top frame), never messages. Title charset `[A-Za-z0-9._:$<>() /+-]`, 1–120 chars. Signature = first 12 hex of sha256 of `kind|title`.
- Clear metadata = signature, kind, title, update seq, Google build, laptop model (DMI product name), report id. Nothing else unencrypted.
- Upload cap 8 MiB (8388608 bytes) of `.enc`. One upload per run. A signature already sent from this device in the last 7 days is not sent again; a pending upload is dropped after 7 days.
- Relay limits: 5 uploads per IP per hour, 200 per day overall; files kept: first 5 per signature per seq, then comment only. Cloudflare free plan.
- Reopen a closed issue only when the hit's seq is above the highest seq seen on that issue.
- Report key: the existing `usb/report.pub`; its private half is `~/.config/gbos86/lab-key/report/report-private.pem` (checked: same modulus).

## Review Focus

1. **Crash loop** (same crash every boot, many boots): one report per signature per 7 days, never one per boot. Test: Task 2 `next() skips a signature sent 3 days ago from another boot`.
2. **Offline for days**: the pending report survives restarts, is retried, and is dropped after 7 days without blocking new ones. Test: Task 2 `pendingExpired`.
3. **Damaged FAT logs** (NUL bytes, a crash block cut in half): no crash of the scanner, no line with a bad title. Test: Task 1 `errors: NULs and a truncated block give no bad line`.
4. **A crash in an app the user installed** (`/data/app/...`, uid ≥ 10000): never reported. Test: Task 1 `errors: user app crashes are skipped`.
5. **Hostile uploads to the public relay** (wrong header, 9 MiB, bad title, flood): 400/413/429, nothing reaches GitHub. Test: Task 5 `rejects ...` cases.

---

### Task 1: Root side — find errors (`sysupdate.sh errors`), boot-completed marker, report size option

**Files:**
- Modify: `usb/hook.sh` (the generated `on property:sys.boot_completed=1` block near line 1661 or 1828: add an init `write` of the marker)
- Modify: `usb/sysupdate.sh` (new `cmd_errors`; `errors` in the main `case`; `errors` action and `boots` option in `cmd_request`; `report` action passes `--boots`)
- Test: `tools/test_system_update.sh` (new section after the bug report section, line ~620)

**Interfaces:**
- Produces: marker file `logs/boot-N/boot-completed` (content `1`), written by init: `write /postinstall/dessert/logs/boot-<N expanded by hook.sh>/boot-completed 1`. No `$` reaches the .rc text.
- Produces CLI: `sysupdate.sh errors G [--since N] [--init]`. Output, `KEY=value` lines then error lines:
  - `current=N` (highest `logs/boot-N`)
  - `report_url=VALUE` (`REPORT_URL=` from `G/dessert.cfg`, empty if missing)
  - `model=TEXT` (`/sys/class/dmi/id/product_name`, chars outside `[A-Za-z0-9 ._()-]` removed, ≤60; tests: `SU_DMI_PRODUCT`)
  - with `--init`: only those three lines.
  - otherwise, for every boot `since ≤ N ≤ current`: `error boot=N kind=K sig=HEX12 title=TITLE`, where K ∈ `app native kernel boot`:
    - `app`: block from `FATAL EXCEPTION` in `crash.txt` → `Process: P` and the first exception line and first `at ` frame → title `P crashed: ExceptionClass at Class.method`.
    - `native`: `F DEBUG` block → `uid:`, `>>> EXE <<<`, `signal N (SIGX)`, first `#NN pc` frame not in `libc.so` → title `basename(EXE) crashed: SIGX in lib.so(func)` (`(func)` only if present).
    - `kernel`: each file in `pstore-prev/` → `RIP: ...:func+0x` → title `kernel oops in func`; no RIP → `kernel panic`.
    - `boot`: a boot `N < current` that has `kmsg.log` but no `boot-completed` → title `boot did not finish`.
  - Java process check uses `pm path` (tests: `SU_PM` = a command that prints `package:/path` lines).
  - The same signature twice in one boot prints once.
- Produces request actions: `errors` with request options `since N` / `init 1` → runs the CLI and responds with its output; `report` accepts `boots 1|2` → `--boots`.

- [ ] **Step 1: Write the failing tests** in `tools/test_system_update.sh`. Fixture: `$T/er/dessert/logs/boot-{4,5,6}`, `dessert.cfg` with `REPORT_URL=https://relay.example/`; boot-4 has `kmsg.log` and no marker; boot-5 has `boot-completed`, a `crash.txt` with: a Java block for `com.android.systemui` (NullPointerException at `com.android.systemui.Foo.bar`), the same block again, a Java block for `com.example.bank` (SU_PM prints `package:/data/app/x/base.apk`), a native block `uid: 0`, `>>> /system/bin/surfaceflinger <<<`, `signal 11 (SIGSEGV)`, frames `#00 ... /apex/com.android.runtime/lib64/bionic/libc.so (abort+...)`, `#01 ... /system/lib64/libgui.so (_ZN7android3FooEv+12)`, a native block `uid: 10123` `>>> /data/app/x/lib/libz.so <<<`, then NUL bytes and a Java block cut after `FATAL EXCEPTION`; boot-6 has `pstore-prev/dmesg-efi-1` with `RIP: 0010:i915_gem_foo+0x12/0x40`. Checks:
  - `errors: --init prints current, report_url and model only` → exactly 3 lines, `current=6`, `report_url=https://relay.example/`, `model=Latitude 7320 Detachable` (SU_DMI_PRODUCT).
  - `errors: a boot without boot-completed is reported` → `error boot=4 kind=boot sig=[0-9a-f]{12} title=boot did not finish`.
  - `errors: java crash, once per boot` → exactly one line `kind=app ... title=com.android.systemui crashed: java.lang.NullPointerException at com.android.systemui.Foo.bar`.
  - `errors: user app crashes are skipped` → no `com.example.bank`, no `libz`.
  - `errors: native crash title skips libc frames` → `title=surfaceflinger crashed: SIGSEGV in libgui.so(_ZN7android3FooEv)`.
  - `errors: kernel oops from pstore` → `boot=6 kind=kernel ... title=kernel oops in i915_gem_foo`.
  - `errors: NULs and a truncated block give no bad line` → every `error` line matches `^error boot=[0-9]+ kind=(app|native|kernel|boot) sig=[0-9a-f]{12} title=[A-Za-z0-9._:$<>() /+-]{1,120}$`.
  - `errors: --since 5 leaves boot 4 out`.
  - `errors: sig is sha256(kind|title) first 12 hex` (compute with `sha256sum` for the boot line).
  - `hook.sh writes the boot-completed marker` → grep the generated rc text for `write /postinstall/dessert/logs/boot-` and `/boot-completed 1`, and no `$` in that line.
- [ ] **Step 2: Run** `BUSYBOX=<stick busybox as the test already uses> sh tools/test_system_update.sh` → the new checks FAIL.
- [ ] **Step 3: Implement** `cmd_errors` (awk over `crash.txt` with `tr -d '\000'` first; titles sanitised to the charset, cut at 120; hash with `sha256sum`), the marker line in hook.sh, the request plumbing (`_since`=`^since \([0-9]\{1,9\}\)$`, `_init`=`^init \(1\)$`, `_boots`=`^boots \([12]\)$`).
- [ ] **Step 4: Run** the test → all PASS; `sh -n usb/hook.sh usb/sysupdate.sh`.
- [ ] **Step 5: Commit** `git add usb/hook.sh usb/sysupdate.sh tools/test_system_update.sh && git commit -m "sysupdate: errors command finds crashes, oopses and unfinished boots"`

### Task 2: App core — `core/ErrorReports.java` (pure logic, tested on the PC)

**Files:**
- Create: `updater-app/src/org/dessert86/updater/core/ErrorReports.java`
- Test: `updater-app/test/org/dessert86/updater/core/CoreTest.java` (new section), run by `tools/test_updater_core.sh`

**Interfaces:**
- Consumes: Task 1's output format.
- Produces:
  - `public static final class Found { public int boot; public String kind, sig, title; }`
  - `public static final class Scan { public int current; public String reportUrl, model; public List<Found> errors; }`
  - `public static Scan parse(String rootOutput)` — keeps only lines matching Task 1's exact patterns; ignores the rest.
  - `public static Found next(List<Found> found, String sentLog, long now)` — first by lowest boot, skipping `boot:sig` pairs in `sentLog` and signatures sent less than 7 days (604800000 ms) ago; `null` if none.
  - `public static String recordSent(String sentLog, Found f, long now)` — appends `sent <boot> <sig> <millis>`; keeps the last 200 lines.
  - `public static String relayUrl(String cfgValue, String builtIn)` — `off` → `null`; a valid `https://` URL → it; empty/null → `builtIn` if valid else `null`. (`http://127.0.0.1` allowed only when `Http.allowPlainHttpForTests`.)
  - `public static String[] headers(Found f, long seq, String googleBuild, String model, String reportId)` → `X-Dessert-Sig, X-Dessert-Kind, X-Dessert-Title, X-Dessert-Seq, X-Dessert-Google, X-Dessert-Model, X-Dessert-Report` (name, value pairs, as `Http.post` takes them).
  - `public static int bootsFor(long encSize, int boots)` → `0` fits (≤ 8388608), `1` retry with one boot (too big and boots = 2), `-1` drop.
  - `public static boolean pendingExpired(long createdMillis, long now)` → older than 7 days.
  - `public enum Outcome { SENT, DROP, RETRY }` and `public static Outcome outcome(int httpStatus)` → 200 SENT; 400, 413 DROP; 429, 5xx, -1 (network) RETRY.
- [ ] **Step 1: Write failing tests** in CoreTest: `parse keeps good lines and drops a line with a bad title`; `next() picks the lowest boot`; `next() skips a pair already sent`; `next() skips a signature sent 3 days ago from another boot`; `next() sends it again after 8 days`; `recordSent keeps 200 lines`; `relayUrl: off, cfg URL, built-in, http refused`; `headers carry the 7 fields`; `bootsFor 8 MiB / 9 MiB with 2 / with 1`; `pendingExpired 6 vs 8 days`; `outcome 200/400/413/429/503/-1`.
- [ ] **Step 2: Run** `sh tools/test_updater_core.sh` → FAIL (class missing).
- [ ] **Step 3: Implement** `ErrorReports.java` (Java 8, no Android imports, like the other `core/` classes).
- [ ] **Step 4: Run** → `UPDATER_CORE_TEST_PASS`.
- [ ] **Step 5: Commit** `feat(app): ErrorReports core: parse, pick, dedupe, relay URL`

### Task 3: App wiring — collect, encrypt, upload in the background

**Files:**
- Create: `updater-app/src/org/dessert86/updater/AutoReport.java`
- Modify: `Report.java` (split the root collection out of `make`), `Prefs.java`, `CheckJob.java` (job `JOB_REPORT = 4`), `BootReceiver.java` (no change if `CheckJob.schedule` does it), `updater-app/build.sh` (`DEFAULT_REPORT_URL` in `BuildInfo`)

**Interfaces:**
- Consumes: Task 1 actions `errors`, `report` with `boots`; Task 2 API; `ReportCrypto.encrypt(InputStream, OutputStream, String modulus)`; `Http.post(url, body, max, headers...)`.
- Produces:
  - `Report.Collected Report.collect(Context c, String description, int boots, Root.Listener l)` with fields `File tgz; String id, baseName`; `Report.make` uses it (behaviour unchanged).
  - `Prefs`: `AUTO_REPORTS = "auto_reports"` (Boolean, unset = not asked), `static Boolean autoReports(Context)`, `static void setAutoReports(Context, boolean, int sinceBoot)`, `static int reportsSince(Context)`, keys `reports_sent_log` (Task 2 log), `reports_history` (last 20 lines `millis<TAB>status<TAB>title`, status `sent #N`, `waiting`, `not sent: reason`).
  - `static void AutoReport.run(Context c)` — no-op unless `autoReports == TRUE`. Order: (1) a pending `files/auto/pending.enc` + `pending.meta` exists → expired: delete, history `not sent: offline for 7 days`; else upload it and stop. (2) `Root.call("errors", since)` → `ErrorReports.parse` → URL via `relayUrl(scan.reportUrl, BuildInfo.DEFAULT_REPORT_URL)`; none → return. (3) `next(...)`; none → return. (4) `Report.collect` with description `Automatic error report\nkind: K\nboot: N\ntitle: T`, boots 2; encrypt to `files/auto/pending.enc` (`.enc` body only, no zip); `bootsFor` → retry with 1 or drop (`not sent: too big`). (5) write `pending.meta` (headers + created millis), `recordSent` now (so a failing upload cannot cause a second collect for the same pair), upload; `outcome` decides delete/keep; history line. Issue number from the JSON answer `{"issue":N}`.
  - `CheckJob`: `JOB_REPORT` at boot (network any, min latency 5 min, deadline 6 h) and periodic every 6 h with network, both only when `autoReports == TRUE`; `onStartJob` runs `AutoReport.run`.
  - `build.sh`: `REPORT_URL=${REPORT_URL:-$(sed -n 's/^REPORT_URL=//p' tools/release.conf | tail -n 1)}`, checked against `^(https://[A-Za-z0-9.-]+(/[A-Za-z0-9._/-]*)?)?$`, written as `static final String DEFAULT_REPORT_URL`.
- [ ] **Step 1: Build** `updater-app/build.sh --test-key` → passes before changes (baseline).
- [ ] **Step 2: Implement** the above. Keep the unencrypted `.tar.gz` deleted in a `finally`, as `Report.make` does.
- [ ] **Step 3: Verify** `updater-app/build.sh --test-key` compiles; `sh tools/test_updater_core.sh` still passes; grep `BuildInfo.java` in `build/updater-app/gen` for `DEFAULT_REPORT_URL`.
- [ ] **Step 4: Commit** `feat(app): send error reports in the background (opt-in)`

### Task 4: App screens — consent card, Settings switch, Sent reports

**Files:**
- Modify: `updater-app/src/org/dessert86/updater/MainActivity.java` (one card, shown while `Prefs.autoReports == null` and `DEFAULT_REPORT_URL` or the cfg URL is set), `SettingsActivity.java` (switch + list)

**Interfaces:**
- Consumes: Task 3 `Prefs` API; `Root.call("errors", init 1)` → `current=N` for `setAutoReports(c, true, N)`; `CheckJob.schedule`.
- Exact copy (owner-facing):
  - Card title: **Send error reports automatically?**
  - Card text: *When something in Project Dessert x86 crashes, Dessert Toolbox can send a report to the maintainer by itself. The report holds this laptop's recent logs, with serial numbers, Wi-Fi names, accounts and e-mail addresses removed, and is encrypted so only the maintainer can read it. Sent with it, not encrypted: what crashed, the update number, the Googlebook OS build and the laptop model. Crashes of apps you installed are never sent. You can change this in Settings.*
  - Buttons: **Send reports** / **Don't send**
  - Settings switch: **Send error reports** — *Encrypted reports when Project Dessert x86 crashes*
  - Settings list title: **Sent reports** (newest first, `date · title · status`; empty: *None yet*)
- [ ] **Step 1: Implement**, in the existing card and Settings style (Material 3, as the other cards).
- [ ] **Step 2: Verify** `updater-app/build.sh --test-key` compiles. On-device check happens in Task 8.
- [ ] **Step 3: Commit** `feat(app): ask before sending error reports; Settings switch and list`

### Task 5: The relay — `tools/report-relay/`

**Files:**
- Create: `tools/report-relay/worker.js`, `tools/report-relay/wrangler.toml`, `tools/report-relay/test.mjs`, `tools/report-relay/README.md`, `tools/test_report_relay.sh`

**Interfaces:**
- Consumes: the 7 headers from Task 2; body = `.enc` from `ReportCrypto` (starts with `dessert86-report-encrypted 1\n`, at least 29+384+16+32 bytes).
- Produces:
  - `export async function handle(request, env, gh)` where `gh(method, url, body, headers) → {status, json}` (tests pass a fake); `export default { fetch: (r, env) => handle(r, env, realGh(env.GITHUB_TOKEN)) }`.
  - `wrangler.toml`: `name = "dessert-report-relay"`, `[vars] REPO = "Stark869/dessert-reports"`, `[[kv_namespaces]] binding = "RELAY"` (id filled at setup). No token.
  - Validation: POST only (else 405); header patterns `sig ^[0-9a-f]{12}$`, `kind ^(app|native|kernel|boot)$`, `title ^[A-Za-z0-9._:$<>() /+-]{1,120}$`, `seq ^[0-9]{1,9}$`, `google ^[A-Za-z0-9._-]{0,40}$`, `model ^[A-Za-z0-9 ._()-]{0,60}$`, `report ^dessert86-[0-9a-f]{8}$` → 400; body > 8388608 → 413; bad magic or too short → 400.
  - Limits (KV): `ip:<CF-Connecting-IP>:<yyyymmddhh>` > 5 → 429; `day:<yyyymmdd>` > 200 → 429; keys expire (`expirationTtl` 7200 / 172800).
  - Per signature KV `sig:<sig>` = `{"issue":N,"maxSeq":S,"kept":{"<seq>":count}}`.
  - File kept when `kept[seq] < 5`: release `reports-YYYY-MM` (GET by tag, create if 404, `target_commitish` default branch), asset `<report>-<yyyymmddhhmmss>.enc` POSTed raw to `uploads.github.com`.
  - Issue: none → POST issue, title `[<kind>] <title> (<sig>)`, labels `auto`, `kind-<kind>`, `sig-<sig>`, body = metadata list + asset link or `file not kept (5 already for update <seq>)`. Exists → comment with the same list; if its state is `closed` and `seq > maxSeq` → PATCH `state: open` first. Then `maxSeq = max(maxSeq, seq)`.
  - Answer 200 `{"issue":N,"stored":true|false}`; GitHub failure → 502.
- [ ] **Step 1: Write failing tests** in `test.mjs` (`node:test`, a fake `gh` that records calls, a Map-backed fake KV): `rejects GET`; `rejects a bad title`; `rejects bad magic`; `rejects 9 MiB with 413`; `limits 6th upload from one IP in an hour (429)`; `limits the 201st of the day`; `first report: creates release, asset, issue with 3 labels`; `second report same sig: comment, no new issue`; `6th report same sig and seq: no asset, comment says not kept`; `closed issue, same seq: comment only`; `closed issue, newer seq: reopened`; `GitHub 500 → 502`. `tools/test_report_relay.sh` runs `node.exe --test "$(wslpath -w tools/report-relay/test.mjs)"` (falls back to `node` when not on WSL) and prints `REPORT_RELAY_TEST_PASS`.
- [ ] **Step 2: Run** `sh tools/test_report_relay.sh` → FAIL.
- [ ] **Step 3: Implement** `worker.js` (no npm dependencies); README: setup steps from the spec, the secrets, how to redeploy.
- [ ] **Step 4: Run** → `REPORT_RELAY_TEST_PASS`; `sh tools/run_tests.sh report_relay`.
- [ ] **Step 5: Commit** `feat: Cloudflare relay for automatic error reports`

### Task 6: Maintainer side — `tools/fetch_reports.sh`

**Files:**
- Create: `tools/fetch_reports.sh`, `tools/test_fetch_reports.sh`

**Interfaces:**
- Consumes: Task 5's releases `reports-YYYY-MM` and `auto` issues; `tools/open_report.sh open FILE.enc --key KEY --out DIR`.
- Produces CLI: `sh tools/fetch_reports.sh [--repo OWNER/NAME] [--key PEM] [--out DIR]`. Defaults: repo from `tools/report-relay/wrangler.toml` `REPO`, key `~/.config/gbos86/lab-key/report/report-private.pem`, out `build/reports`. Prints open `auto` issues (number, title, comment count); downloads `.enc` assets not yet in `out/enc/`; opens each into `out/open/<name>/`; prints each REPORT.md path. Env `GH` and `OPEN_REPORT` override the commands (tests).
- [ ] **Step 1: Write failing test** with a fake `GH` script (canned `release list`, `release download`, `issue list` output) and a fake `OPEN_REPORT`: `lists open issues`; `downloads only new assets`; `opens each new one and prints REPORT.md`; `second run downloads nothing`. Prints `FETCH_REPORTS_TEST_PASS`.
- [ ] **Step 2: Run** → FAIL. **Step 3: Implement.** **Step 4: Run** → PASS.
- [ ] **Step 5: Commit** `feat: tools/fetch_reports.sh downloads and opens error reports`

### Task 7: Docs and the full test run

**Files:**
- Modify: `docs/system-update.md` (section "Automatic error reports": what is sent, consent, `REPORT_URL`, relay, fetch script), `README.md` (one line in the features list), `AGENTS.md` (one line under "Workflow with the user": new reports arrive as issues in `Stark869/dessert-reports`; read them with `tools/fetch_reports.sh`)
- [ ] **Step 1: Write** the docs.
- [ ] **Step 2: Run** `sh tools/run_tests.sh system_update updater_core report_relay fetch_reports` → all PASS; `sh -n usb/hook.sh usb/install.sh usb/stage0_init.sh usb/apex_patch.sh usb/sysupdate.sh`.
- [ ] **Step 3: Commit** `docs: automatic error reports`; push the branch, open the PR, merge it (owner's standing rule).

### Task 8: Setup with the owner, deploy, first real report (manual, needs the owner)

- [ ] **Step 1:** Owner creates the private repo: `gh repo create Stark869/dessert-reports --private --add-readme` (after their yes; a release needs a commit).
- [ ] **Step 2:** Owner creates a fine-grained token: repository `Stark869/dessert-reports` only, permissions Contents read/write, Issues read/write, expiry 1 year (note the date in HANDOFF).
- [ ] **Step 3:** Owner makes a free Cloudflare account; from `tools/report-relay/`: `npx wrangler login`, `npx wrangler kv namespace create RELAY` (put the id in `wrangler.toml`, commit), `npx wrangler secret put GITHUB_TOKEN` (owner pastes), `npx wrangler deploy` → note the `https://dessert-report-relay.<sub>.workers.dev` URL.
- [ ] **Step 4: Smoke test** from WSL: POST a valid-format dummy `.enc` with the 7 headers (kind `boot`, title `relay smoke test`) → 200 and an issue in the private repo; a second POST with a bad title → 400. Close the smoke issue.
- [ ] **Step 5:** Put `REPORT_URL=<worker URL>` in `tools/release.conf`, rebuild the app with the release key (`updater-app/build.sh`), commit `usb/dessert86-updater.apk` with `usb/sysupdate.sh`/`usb/hook.sh` changes. Publishing an update only when the owner asks.
- [ ] **Step 6: On the laptop** (after the update): the card appears; answer yes. Make a failed boot on purpose: hold the power button during the next Android boot animation, then boot normally → within ~5 min after the boot a `boot did not finish` report → check `Settings > Sent reports`, the issue, and `tools/fetch_reports.sh`. Add a dated HANDOFF line with what was seen.
