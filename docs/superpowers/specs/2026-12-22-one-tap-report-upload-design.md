# One-tap problem reports — design (2026-12-22, approved by the owner)

**Why:** "Report a problem" saves a zip that the user has to attach to a GitHub issue by hand. Project issue 125 came without its zip.
Goal: a user reports a problem without GitHub, and the maintainer always gets the logs.

**Approaches**
1. *(chosen)* The existing relay (`tools/report-relay`) accepts a new kind, `manual`. Needs one relay deploy before the app ships.
2. Send them as kind `app`: no relay change, but they would mix with real crashes.
3. Upload straight to GitHub: a secret token in a public app. Rejected.

**Design**
- *App:* **Send report** collects, encrypts and uploads in one tap; success shows the report id and **Copy**. A failure shows a plain reason, and
  the button becomes **Try again**: it sends the same encrypted file while the text is unchanged. **Save as file** is the old zip + GitHub + Share flow.
- *Consent:* the tap. The card says what is sent and what is readable. It does not depend on, or change, the automatic reports' switch.
- *Clear metadata:* as for automatic reports. The title is always `Problem report`; the relay refuses any other, so the user's text can only travel encrypted.
- *Relay:* a random signature per report, so each gets its own private issue, label `manual`. Limits unchanged (8 MiB, 5 per IP and hour, 200 a day).
  Too big with two boots of logs: one boot.
- *Maintainer:* `tools/fetch_reports.sh` lists `manual` issues too; downloading and opening are unchanged.

**Non-goals:** pictures, replies inside the app, a queue that sends later by itself.

**Order:** deploy the relay first, then publish the app. An app that meets an old relay gets HTTP 400 and offers Save as file.
