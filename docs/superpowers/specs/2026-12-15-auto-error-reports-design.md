# Automatic error reports — design (2026-12-15)

## Why
Project Dessert x86 runs on devices other than the maintainer's laptop. Today an error reaches the maintainer only if
someone boots the stick, or makes a bug report in Dessert Toolbox and attaches the zip to a GitHub issue by hand. Most
errors on other devices are never seen. Goal: errors on any device running our builds reach the maintainer by themselves.

## Goals
- Detect errors on the device without the user doing anything: app crashes (FATAL EXCEPTION), native crashes,
  kernel oops/panic (pstore records), and boots that never reached `sys.boot_completed`.
- Send them, already encrypted with the existing report key (`dessert/report.pub`), to a private place only the
  maintainer reads.
- One place to see them: issues in a private GitHub repo, one issue per distinct error, with a count of hits.
- Maintainer side: one command lists new reports and decrypts them.

## Non-goals
- No live telemetry, usage stats or analytics. Only errors.
- No crash dashboard of a third party (Sentry etc. were rejected: they would see logs unencrypted).
- No change to the manual bug report card; it stays as it is.

## Anti-goals (a failure even if it works)
- Sending anything without the device owner's OK.
- Any secret (token, key) in the public repo or in the build.
- Unencrypted logs leaving the device, or personal data in the clear metadata.
- Using noticeable battery, data or storage; a crash loop must not become an upload loop.
- The relay becoming a free file host or spam channel for anyone who finds its URL.

## Constraints
- The repo is public; builds carry no secrets. Anyone can call the relay.
- GitHub's API cannot attach files to issues; files must be stored somewhere the API can write.
- Logs on DESSERTSYS (FAT) can be damaged after a hard power-off; collection must be damage-tolerant (it already is:
  `su_report_copy`).
- The maintainer owns the accounts (Cloudflare, the private repo, the token).

## Approaches considered
1. **Relay (chosen by the owner).** Toolbox uploads the encrypted report to a small Cloudflare Worker; the Worker holds
   a GitHub token scoped to one private repo and files/updates an issue. Free, encrypted end to end, needs a
   Cloudflare account.
2. Sentry-style crash service: ready dashboard, public DSN is safe, but the third party sees logs; only summaries could go.
3. No server: Toolbox opens a pre-filled issue and the user taps Submit. Not automatic, needs a GitHub account.

## Design

### On the device
- **Detection (root side, `sysupdate.sh`):** a new `errors` command scans the boots not yet scanned
  (`logs/boot-N/`, recorded in `dessert/reports/scanned`) for: FATAL EXCEPTION / native crash blocks in `crash.txt`,
  files in `pstore-prev/`, and a previous boot whose logs show no boot_completed. For each it prints a **signature**:
  kind + process + exception class / top frame (for kernel: the first `RIP:`/`BUG:` line with addresses stripped),
  hashed to 12 hex chars, plus a one-line human title. Same error = same signature on every device.
  *(Builder-check call)* Only **our** processes count: system/platform processes (uid < 10000), apps under `/system`,
  `/system_ext`, `/product`, `/vendor`, `com.google.*`, `com.android.*`, `org.dessert86.*`. Crashes of apps the user
  installed are skipped entirely: they are not our bugs, and their names would show which apps the owner uses.
  The title is built **only from fixed parts** (kind, process, exception class, top frame). Never the exception
  message: messages can hold paths, URLs or account names, and the title travels in the clear.
- **Which boots:** only boots that started after the owner said yes. Older boots are never scanned (they would be
  tagged with the wrong seq).
- **When:** Toolbox runs the check at `BOOT_COMPLETED` (existing `BootReceiver`) and from its periodic `CheckJob`.
- **Report:** for each new signature (not sent from this device in the last 7 days) Toolbox builds the existing
  encrypted report (`Report.make`, 2 boots) with an automatic description (signature, title, which boot). One upload
  per check at most, so a crash loop sends one report per boot at most, and the 7-day memory stops repeats.
- **Upload:** HTTPS POST to the relay URL, body = the encrypted `.enc` file, headers with the clear metadata (below).
  Retry on the next check if offline; give up on a report after 7 days. Wi-Fi or any network: reports are capped at
  8 MiB (the collector already keeps the last 4 MiB per file; drop the oldest boot if still too big).
- **Clear metadata (the only unencrypted data):** signature, title, kind, Dessert update seq, Google build,
  laptop model (DMI product name), report id (the existing random per-install id). No serials, accounts or MACs.
- **Consent:** after an update installs this feature, Toolbox shows one card: "Send error reports automatically?"
  with what is sent in plain words; No by default until answered. A switch "Send error reports" in Settings.
  A list "Sent reports" in Settings shows the last 20 (title, date, status).
- **Relay URL:** *(builder-check call)* built into the app (`updater-app/build.sh` writes it into the build, like the
  feed source), overridable by `REPORT_URL=` in `dessert.cfg` (`REPORT_URL=off` disables). A built-in default is
  needed because updates never change an installed `dessert.cfg` (protected path in `sysupdate.sh`). Forks set their
  own at build time.

### The relay (`tools/report-relay/`, Cloudflare Worker, in the public repo, no secrets in it)
- Secrets (set with `wrangler secret`): GitHub fine-grained token, access only to the private repo
  `Stark869/dessert-reports`, permissions Issues + Contents read/write.
- Checks every upload: POST only, body starts with `dessert86-report-encrypted 1\n`, size ≤ 8 MiB, metadata fields
  match strict patterns (hex signature, numeric seq, title ≤ 120 printable chars). Anything else: 400.
- Limits: per IP 5 uploads/hour, global 200/day (Cloudflare KV counters, free tier). Over the limit: 429, the app retries later.
- Stores the file *(builder-check call)* as a **release asset** in the private repo: one release per month
  (`reports-YYYY-MM`), asset `<report-id>-<time>.enc`, uploaded as raw bytes to `uploads.github.com` (the Worker
  streams the body through, so it stays within the free plan's CPU limit; the Contents API would need base64 of up to
  8 MiB in the Worker). Free plan is a requirement.
- **Bounded storage** *(builder-check call)*: keep the files of the first 5 reports per signature per seq; after that
  the relay only adds a comment (device model, seq) and drops the file. Counters in KV.
- Issue per signature: title `[kind] <title> (<signature>)`. If an open issue with that signature exists (search by
  label `sig-<signature>`), add a comment (device model, seq, link to the file); else open one with labels
  `auto`, `kind-<kind>`, `sig-<signature>`. *(Builder-check call)* When an issue is closed, the seq it was fixed in
  is the **highest seq seen on that issue so far** (KV keeps it per signature, updated at each hit). A hit from a
  seq above that reopens it; hits from that seq or older (laptops not yet updated) only add to the count, no reopen.
- Answers 200 with the issue number; the app shows it in "Sent reports".

### The maintainer side
- `tools/fetch_reports.sh`: lists open `auto` issues in the private repo (gh CLI), downloads new `.enc` files to
  `build/reports/`, opens each with `tools/open_report.sh open ... --key report-private.pem`, prints REPORT.md paths.
  The private key stays outside every repo (as today).
- GitHub notifies the maintainer by e-mail/app on each new issue: that is the "comes to us automatically" part.

### Setup (once, by the owner, with help)
1. Create the private repo `Stark869/dessert-reports`.
2. Create the fine-grained token for it.
3. Create a free Cloudflare account; `wrangler login` and `wrangler deploy` from WSL; set the token secret.
4. Put the Worker URL in `usb/dessert.cfg` (`REPORT_URL=`), ship it in the next update.

## Left to the builder
- Exact crash-block parsing and frame normalisation (keep it simple; tune on real logs).
- How "no boot_completed" is detected from the existing logs (a marker file written at boot_completed is fine).
- KV schema for the counters; Worker code structure; tests (shell tests in `tests/`, a Worker unit test with a
  fake GitHub).
- UI wording and layout, following the app's Material 3 style.
