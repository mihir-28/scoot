#!/bin/zsh
# Writes the licenses of the libraries inside mtp-engine, which ask to travel with the app: scripts/licenses.sh <file>
set -e
cd "${0:A:h:h}"
export PATH="$HOME/.cargo/bin:$PATH"
cargo metadata --format-version 1 --locked --filter-platform aarch64-apple-darwin --manifest-path engine/Cargo.toml |
  python3 -I -c '
import json, pathlib, sys
data = json.load(sys.stdin)
packages = {p["id"]: p for p in data["packages"]}
nodes = {n["id"]: n for n in data["resolve"]["nodes"]}
root = data["resolve"]["root"]
todo, used = [root], set()
while todo:
    at = todo.pop()
    if at in used: continue
    used.add(at)
    # Only what ends up in the program, not what builds or tests it.
    todo += [d["pkg"] for d in nodes[at]["deps"] if any(k["kind"] is None for k in d["dep_kinds"])]
used.discard(root)
texts, bare = {}, []
for p in sorted((packages[i] for i in used), key=lambda p: p["name"]):
    folder = pathlib.Path(p["manifest_path"]).parent
    found = sorted(f for f in folder.iterdir() if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "COPYRIGHT", "UNLICENSE")))
    # Where a library offers a choice, MIT is the one Scoot uses.
    mit = [f for f in found if "MIT" in f.name.upper()]
    if "MIT" in (p["license"] or "") and mit: found = mit + [f for f in found if f.name.upper().startswith("NOTICE")]
    name = p["name"] + " " + p["version"]
    if not found: bare.append(name + ", " + (p["license"] or "?") + (", by " + ", ".join(a.split(" <")[0] for a in p["authors"]) if p["authors"] else "")); continue
    texts.setdefault("\n\n".join(f.read_text(errors="replace").strip() for f in found), []).append(name)
print("Scoot is built with these open source libraries, and the Rust standard library (MIT or Apache-2.0).\nThank you to everyone who made them.")
for text, names in texts.items(): print("\n" + "=" * 80 + "\n" + ", ".join(names) + "\n" + "=" * 80 + "\n\n" + text)
if bare: print("\n" + "=" * 80 + "\nThese come without a license file of their own\n" + "=" * 80 + "\n\n" + "\n".join(bare))
' > "$1"
