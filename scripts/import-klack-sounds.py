#!/usr/bin/env python3
"""Turn the keyboard sound packs of an installed Klack.app into plain WAV files for Perch's keystroke sounds.

Personal use only: the recordings are Klack's, so the WAVs stay in this private repository (like the vendor artwork) and are never shared.

What a .ksnd file is (worked out from the files):
  * 16-bit big-endian PCM at 44.1 kHz, stored BACKWARDS in time (every key-down peaks at the end of the file), followed by a 42-byte footer;
  * XORed with ONE 90-byte key that every file shares (MASTER_KEY below); each file simply starts at a different place in it (an even number of
    bytes in, always a multiple of 10 in practice). The offset is found per file as the one that leaves the least energy in the audio;
  * mono in six of the packs, and two-channel (left and right interleaved) in Super Red, which is mixed down to mono here.

The key was recovered from the files themselves: a first estimate from the smoothest recordings, lined up by offset and voted per byte, then
refined against about 46,000 of the quietest rows from all 873 files (a key byte is right when the quiet parts of every recording come out
near zero). It did not change on three further passes. Getting this wrong shows as a faint buzz at 980 Hz or as crackle, and per-file guesses
did exactly that on the bright, loud packs, which is why the key is shared here rather than guessed for each file.

    scripts/import-klack-sounds.py [/Applications/Klack.app]      writes Resources/KeyboardSounds/<Pack>/<n>-down.wav, <n>-up.wav and packs.json,
                                                                  and the Return-key bell as Resources/KeyboardSounds/ding-down.wav, ding-up.wav and ding.wav
"""
import glob, json, os, struct, sys, wave
from multiprocessing import Pool

P = 90
RATE = 44100
FOOTER = 42
MASTER_KEY = bytes.fromhex(
    "2758735934644b70577a22426d4c39614a763758635934744b60577a32427d4c39714a663758735924744b70576a32426d4c29714a76"
    "3748735934745b70577a32526d4c39715a763758734934744b70477a32426d5c39714a76")

def sample(h, l):
    v = (h << 8) | l
    return v - 65536 if v >= 32768 else v

def find_offset(b):
    """Where in the shared key this file starts: the offset that leaves the least energy over a spread of rows."""
    rows = (len(b) - FOOTER) // P
    if rows < 4:
        return 0
    step = max(rows // 40, 1)
    best = None
    for off in range(0, P, 2):
        cost = 0
        for r in range(0, rows, step):
            o = r * P
            for j in range(0, P, 2):
                m = (j + off) % P
                cost += abs(sample(b[o + j] ^ MASTER_KEY[m], b[o + j + 1] ^ MASTER_KEY[m + 1]))
        if best is None or cost < best[0]:
            best = (cost, off)
    return best[1]

def decode(b):
    off = find_offset(b)
    body = bytes(x ^ MASTER_KEY[(i + off) % P] for i, x in enumerate(b[:-FOOTER]))
    n = len(body) // 2
    return list(struct.unpack(">%dh" % n, body[: n * 2]))[::-1]          # stored backwards: play it the right way round

def is_stereo(s):
    """Two channels interleaved: the neighbouring samples are not near each other (the channels differ), but the ones two apart are."""
    left, right = s[0::2], s[1::2]
    m = min(len(left), len(right))
    if m < 50:
        return False
    between = sum(abs(left[i] - right[i]) for i in range(m)) / m
    along = sum(abs(left[i + 1] - left[i]) for i in range(m - 1)) / (m - 1) + 1e-9
    return between / along > 1.3

def convert(job):
    src, dst = job
    try:
        s = decode(open(src, "rb").read())
        if is_stereo(s):
            s = [(s[i] + s[i + 1]) // 2 for i in range(0, len(s) - 1, 2)]       # mixed down to mono
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with wave.open(dst, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
            w.writeframes(struct.pack("<%dh" % len(s), *s))
        return None
    except Exception as e:                                # a file that is not audio is skipped, and said so
        return "%s: %s" % (src, e)

def main():
    app = sys.argv[1] if len(sys.argv) > 1 else "/Applications/Klack.app"
    root = os.path.join(app, "Contents/Resources")
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "KeyboardSounds")
    packs = sorted(d for d in os.listdir(root) if os.path.isdir(os.path.join(root, d)) and glob.glob(os.path.join(root, d, "*-down.ksnd")))
    jobs = []
    for pack in packs:
        for f in sorted(glob.glob(os.path.join(root, pack, "*.ksnd"))):
            jobs.append((f, os.path.join(out, pack, os.path.basename(f)[:-5] + ".wav")))
    # The typewriter bell Klack plays on the Return key ("Play ding sound on return key"): ding-down and ding-up (and ding), shared by every pack.
    for name in ("ding-down", "ding-up", "ding"):
        f = os.path.join(root, name + ".ksnd")
        if os.path.exists(f):
            jobs.append((f, os.path.join(out, name + ".wav")))
    print(len(jobs), "files in", len(packs), "packs")
    with Pool() as pool:
        errors = [e for e in pool.imap_unordered(convert, jobs, chunksize=4) if e]
    for e in errors:
        print("skipped", e)

    # Which key sounds are the big ones (space, return and so on): the longest recordings. Written next to the packs.
    index = {}
    for pack in packs:
        sizes = {}
        for f in glob.glob(os.path.join(out, pack, "*-down.wav")):
            n = int(os.path.basename(f).split("-")[0])
            with wave.open(f) as w:
                sizes[n] = w.getnframes()
        ups = {int(os.path.basename(f).split("-")[0]) for f in glob.glob(os.path.join(out, pack, "*-up.wav"))}
        keys = sorted(n for n in sizes if n in ups)
        large = [n for n, _ in sorted(((n, sizes[n]) for n in keys), key=lambda t: -t[1])][:4]
        index[pack] = {"keys": keys, "large": large}
    with open(os.path.join(out, "packs.json"), "w") as f:
        json.dump(index, f, indent=1, sort_keys=True)
    print("packs.json written:", {p: len(v["keys"]) for p, v in index.items()})

if __name__ == "__main__":
    main()
