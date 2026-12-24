#!/bin/sh
# Rebuild the Mac-derived part of the Chinese string table.
#
#   tools/sync-localization.sh [path-to-freer-mac]
#
# Freer/Localization/zh-Hans.lproj/Localizable.strings has two parts. The
# iOS-only entries above the "from the Mac app's table" line are kept, and
# win over the Mac's for the same key. What follows is replaced with the
# Mac's current table, "this Mac" reworded as "this device" in keys and
# values.
#
# No key is ever lost: one found below the line that the Mac's table does
# not have (written here by hand, or since reworded on the Mac) is moved
# above it and named in the output. Delete it there if nothing uses it.
set -eu
cd "$(dirname "$0")/.."
MAC="${1:-../../MacApp/FreerForMac}"
python3 - "$MAC/Sources/FreerForMac/Localization/zh-Hans.lproj/Localizable.strings" \
    Freer/Localization/zh-Hans.lproj/Localizable.strings <<'PY'
import os, re, subprocess, sys

src, out = sys.argv[1:]
MARK = "/* ---- from the Mac app's table ---- */\n"
# Comments are matched too, so that a quoted line inside one is not an entry.
TOKEN = re.compile(
    r'/\*.*?\*/|//[^\n]*|"((?:[^"\\]|\\.)*)"\s*=\s*"(?:[^"\\]|\\.)*"\s*;', re.S)

def entries(text):
    return {m[1]: m[0] for m in TOKEN.finditer(text) if m[1] is not None}

def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()

old = read(out)
if old.count(MARK) != 1:
    sys.exit(f"{out}: expected the marker line exactly once")
own, below = old.split(MARK)

mac = read(src)
for pattern, to in ((r"this Mac", "this device"), (r"your Mac", "your device"),
                    (r"这台 Mac ([^ -~])", r"这台设备\1"), (r"这台 Mac", "这台设备"),
                    (r"本 Mac", "本设备"), (r"你的 Mac", "你的设备")):
    mac = re.sub(pattern, to, mac)
mac_keys = entries(mac)
if not mac_keys:
    sys.exit(f"{src}: no entries found")

own_keys = entries(own)
moved = {k: e for k, e in entries(below).items() if k not in mac_keys and k not in own_keys}
if moved:
    own = own.rstrip("\n") + "\n" + "".join(e + "\n" for e in moved.values()) + "\n"
    own_keys.update(moved)

# A key given above the line is left out below it.
lines = []
for line in mac.splitlines(keepends=True):
    m = TOKEN.fullmatch(line.strip())
    if not (m and m[1] is not None and m[1] in own_keys):
        lines.append(line)
new = own + MARK + "\n" + "".join(lines)

lost = entries(old).keys() - entries(new).keys()
if lost:
    sys.exit(f"nothing written: these would be lost: {sorted(lost)}")
tmp = out + ".tmp"
try:
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(new)
    subprocess.run(["plutil", "-lint", "-s", tmp], check=True)
    os.replace(tmp, out)
finally:
    if os.path.exists(tmp):
        os.remove(tmp)

added = len(entries(new).keys() - entries(old).keys())
print(f"{out}: {len(entries(new))} entries, {added} new from the Mac")
if moved:
    print(f"{len(moved)} not in the Mac's table, moved above the line:")
    for k in moved:
        print("  " + k)
PY
