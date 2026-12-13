#!/usr/bin/env python3
"""Writes the Latitude 7320 Detachable speaker profiles usb/audio/dsp/latitude_7320_<profile>.ini.

dsp.ini as Google's audio service (dras, ChromeOS CRAS format) reads it from /vendor/etc/audio/<card dir>/dsp.ini:
  [src] source -> [eq] eq2 -> [comp] drc -> [snk] sink, device=speaker.
  eq2: input_4.. = stages of 8 values (type, Hz, Q, gain dB for the left channel, the same for the right), at most 10 stages
       (dras EQ2::new_from_ini_sequence: len <= 80 and len % 8 == 0). Types (CRAS biquad): 2 highpass, 4 lowshelf,
       5 highshelf, 6 peaking. For highpass the "Q" is the resonance in dB (0 = no peak).
  drc: input_4.. = exactly 25 values (DRCParams::new_from_ini_sequence): emphasis_disabled, then 3 bands, each
       "crossover Hz (0 for the first), enable, threshold dB, knee dB, ratio, attack s, release s, post gain dB".
The laptop has one RT1316 amplifier ("rt1316-l1-mono"): both channels get the same filters.
Not measured: a conservative starting point for 13-inch tablet speakers (no boost below the high-pass, at most +4.5 dB).
Run: python3 tools/gen_speaker_dsp.py   (rewrites the files; tools/test_audio_config.sh checks them)
"""
import os

PROFILES = {
    # name: (eq stages [(type, Hz, Q, dB)], drc bands [(crossover Hz, threshold, knee, ratio, attack, release, post gain)])
    "balanced": ([(2, 140, 0.0, 0.0), (6, 220, 1.0, 3.5), (6, 600, 1.4, -2.0), (6, 3000, 1.0, 1.5), (5, 9000, 0.707, 2.0)],
                 [(0, -24, 20, 3.0, 0.005, 0.2, 2.0), (250, -20, 20, 2.0, 0.005, 0.2, 2.0), (2500, -22, 15, 3.0, 0.002, 0.15, 0.5)]),
    "bass":     ([(2, 120, 0.0, 0.0), (6, 190, 0.9, 4.5), (6, 600, 1.4, -2.0), (6, 3000, 1.0, 1.0), (5, 9000, 0.707, 1.5)],
                 [(0, -26, 20, 3.5, 0.005, 0.25, 2.5), (250, -20, 20, 2.0, 0.005, 0.2, 1.5), (2500, -22, 15, 3.0, 0.002, 0.15, 0.0)]),
    "vocal":    ([(2, 170, 0.0, 0.0), (6, 250, 1.0, 1.0), (6, 600, 1.4, -2.5), (6, 2500, 1.0, 3.0), (5, 8000, 0.707, 1.0)],
                 [(0, -24, 20, 2.0, 0.005, 0.2, 0.5), (300, -22, 20, 2.5, 0.005, 0.2, 2.5), (3000, -22, 15, 3.0, 0.002, 0.15, 1.0)]),
}

def fmt(v):
    return ("%g" % v)

def ini(name, eq, drc):
    out = ["; Project Dessert x86 Latitude 7320 Detachable speaker profile: %s (written by tools/gen_speaker_dsp.py, do not edit)" % name,
           "[src]", "label=source", "device=speaker", "output_0={w0:0}", "output_1={w0:1}", "",
           "[eq]", "label=eq2", "input_0={w0:0}", "input_1={w0:1}", "output_2={w1:0}", "output_3={w1:1}"]
    vals = []
    for t, f, q, g in eq:
        vals += [t, f, q, g] * 2
    assert len(vals) % 8 == 0 and len(vals) <= 80
    out += ["input_%d=%s" % (4 + i, fmt(v)) for i, v in enumerate(vals)]
    out += ["", "[comp]", "label=drc", "input_0={w1:0}", "input_1={w1:1}", "output_2={w2:0}", "output_3={w2:1}"]
    d = [1]
    for f, thr, knee, ratio, att, rel, post in drc:
        d += [f, 1, thr, knee, ratio, att, rel, post]
    assert len(d) == 25
    out += ["input_%d=%s" % (4 + i, fmt(v)) for i, v in enumerate(d)]
    out += ["", "[snk]", "label=sink", "device=speaker", "input_0={w2:0}", "input_1={w2:1}", ""]
    return "\n".join(out)

here = os.path.dirname(os.path.abspath(__file__))
for name, (eq, drc) in PROFILES.items():
    p = os.path.join(here, "..", "usb", "audio", "dsp", "latitude_7320_%s.ini" % name)
    with open(p, "w") as fh:
        fh.write(ini(name, eq, drc))
    print(os.path.normpath(p))
