#!/usr/bin/env bash
# Uvozi prednje ilustracije opština (poleđine namerno ne, zbog veličine aplikacije) (888×561 PNG) u Resources/CardArt kao HEIC + slim municipalities.json.
# Upotreba: scripts/import-card-art.sh <serbia_card_assets folder>
set -euo pipefail
SRC="${1:?putanja do serbia_card_assets}"
DEST="$(cd "$(dirname "$0")/.." && pwd)/Resources/CardArt"
rm -rf "$DEST" && mkdir -p "$DEST"

python3 -I - "$SRC" "$DEST" <<'PY'
import json, subprocess, sys, os
src, dest = sys.argv[1], sys.argv[2]
entries = json.load(open(os.path.join(src, "municipalities.json")))
def convert(rel, out):
    subprocess.run(["sips", "-s", "format", "heic", "-s", "formatOptions", "70",
                    os.path.join(src, rel), "--out", os.path.join(dest, out)],
                   check=True, stdout=subprocess.DEVNULL)
slim = []
for e in entries:
    convert(e["front"], f'{e["id"]}-front.heic')
    slim.append({k: e[k] for k in ("id", "nameLatin", "nameCyrillic", "aliases")})
convert("art/default/front.png", "default-front.heic")
json.dump(slim, open(os.path.join(dest, "municipalities.json"), "w"), ensure_ascii=False, indent=1)
print(f"{len(slim)} opština uvezeno")
PY
du -sh "$DEST"
