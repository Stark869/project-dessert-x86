# Ports study, 2026-12-22

What is new since `docs/ports-study-2026-12-21.md`. Read as source, issues and logs; checked against Dessert `origin/main`.

Covered: gbOS86 issues, PRs and commits updated since 12-20, and its forks pushed since then (DerpyMario, jprorikon); CapivaOS (LineageOS 24 for
PCs) `lineage-next` up to `bbed09e0b`, its changelogs 20261219-0922 to 20261221-1630 and about 80 issues; googlebook-nabu, gbos-waydroid,
gbos-launcher, MateBook 14s, HONOR PTL, GooglebookOS-images, opd2415; GitHub searches for other Android 17 PC projects (nothing new for bare metal).

## Taken (kernel #104)

| Fix | Helps | Source |
|---|---|---|
| Bluetooth never turns on: the controller lists LE Read Buffer Size v2 and refuses it | Intel Wireless-AC 9560 (`8087:0aaa`), Qualcomm WCN6855 (`0489:e0d0`), any controller without LE ISO that does the same | issue 125; sherazp995 `e4abf61`; CapivaOS `ed81b5b15` (#464, same reporter, confirmed) |
| Barrot USB Bluetooth dongles dead after Bluetooth is turned off and on | `33fa:*` dongles | CapivaOS `5a9fe178c` (#459, confirmed); theirs covers every adapter, ours only Barrot, to keep battery life |

The 12-20 study had set the first one aside until a report showed it.

## Open, not taken

| Item | Why not now |
|---|---|
| Surface Pro 4-7: IPTS touch screen aborts s2idle (CapivaOS `646bb0ae7`) | Their fix needs a matching change in the health HAL, which is Google's here. Take it when a Surface report shows aborted sleeps |
| Newer Berberis: emulator image `x86_64-37.2_r08` (CapivaOS #467) plus two binary fixes (`b41220774`) | `tools/make_berberis17.py` uses 37.0_r08, the copy tried with Dessert. 37.2 can be tried with `--url` or `--input` |
| Samsung Galaxy Chromebook 2 (gbOS86 #168): right speaker, s2idle instead of S3 | The author offers PRs, no code published yet. The ChromeOS EC part is in Dessert since kernel #98 |
| ThinkPad fan modes (`21f254930`) | Dessert has no fan control |
| Latitude 7410 Chromebook sensor hub firmware (`7a419e8b0`) | Their own user reports that it does not work yet; the firmware is Google's |
| Samsung Chromebook 3 clock (`856edf889`), RT5650 (`fc11c998d`) | Braswell, older than 6th gen |
| GC5024 camera (`3c60eedcd`), IPU3 photo fixes | For their libcamera build |
| AVRCP volume stuck after a headset reconnects (nabu #21) | Google's Bluetooth app, no fix published. Workaround: Bluetooth off and on |

## Already in Dessert

- KernelSU panics on 12th/13th gen Intel (CapivaOS #494, #498; the panic trace is a CET-IBT fault): our command line has `ibt=off`.
- gbOS86 #176 (ELAN touchpads), #167 (hide boot messages), #156 and #152 (keyboard light), ChromeOS EC drivers of #168.
- MateBook 14s touchpad IDC ("Skipping insecure file"): fixed on 12-21. CapivaOS `vm.max_map_count`, card reader, ES8336, SFH 1.1: kernel #102.
- gbOS86 #177 (Latitude 7420 speaker crackle): no logs in the report, nothing to act on.
