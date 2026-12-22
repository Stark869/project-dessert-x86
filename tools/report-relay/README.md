# Error report relay

A Cloudflare Worker that receives the error reports sent by Dessert Toolbox (automatic ones, and those a user sends with **Send report**) and files them in a private GitHub repository. The design is in `docs/superpowers/specs/2026-12-15-auto-error-reports-design.md`.

- **What arrives:** the encrypted report (only the maintainer's `report-private.pem` opens it) and seven clear headers: signature, kind, title, update number, Google build, laptop model and report id.
- **What it does:**
  - Keeps the file as a release asset (release `reports-YYYY-MM`), only the first 5 per signature and update.
  - Opens one issue per signature, with labels `auto`, `kind-…` and `sig-…`. Later reports of the same error add a comment.
  - Reopens a closed issue only for a newer update.
  - A user's report (kind `manual`) always gets its own issue, label `manual`. Its title is fixed; the user's text is only in the encrypted file.
- **Limits:** 5 reports per IP per hour, 200 per day overall, counted in one Durable Object (`RelayLimiter`) so parallel uploads cannot slip past. Bodies over 8 MiB are refused, and so is anything that isn't a report.
- **Free plan:** it fits Cloudflare's free plan (Workers and KV).

## Setup (once)

1. Create the private repository, with one commit (a release needs one):
   ```bash
   gh repo create Stark869/dessert-reports --private --add-readme
   ```
2. Create a fine-grained GitHub token:
   - Repository: `Stark869/dessert-reports` only.
   - Permissions: Contents read/write, Issues read/write.
   - Expiry: one year. Note the date in HANDOFF.md.
3. Log in to Cloudflare from this folder (it opens a browser). The account is free.
   ```bash
   npx wrangler login
   ```
4. Create the KV namespace and put the id it prints into `wrangler.toml`:
   ```bash
   npx wrangler kv namespace create RELAY
   ```
5. Store the token. Paste it when asked; it never goes into the repository.
   ```bash
   npx wrangler secret put GITHUB_TOKEN
   ```
6. Deploy. It prints `https://dessert-report-relay.<account>.workers.dev`:
   ```bash
   npx wrangler deploy
   ```
7. Put that address in `tools/report-relay/url` and rebuild the app (`updater-app/build.sh` builds it in).

The project's relay runs at `https://dessert-report-relay.dessert86.workers.dev/`. It was set up on 2026-12-17; the GitHub token expires on 2027-12-16.

## Changing it

Edit `worker.js`, then:

```bash
sh tools/test_report_relay.sh
```

```bash
npx wrangler deploy
```

A token that expires stops new reports; the app keeps each one and retries it for 7 days. Renew it with `npx wrangler secret put GITHUB_TOKEN`.

## Reading the reports

```bash
sh tools/fetch_reports.sh
```

It lists the open issues and downloads and decrypts the new files into `build/reports/`.
