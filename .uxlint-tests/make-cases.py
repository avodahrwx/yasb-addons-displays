"""Writes the fixtures and yasb-uxlint cases for Displays. Run it again before each run: the pending change's
deadline is relative to now.

    python .uxlint-tests/make-cases.py
"""
import json, shutil, time, zlib
from pathlib import Path

HERE = Path(__file__).parent
FIX, CASES = HERE / "fixtures", HERE / "cases"
# The yasb-uxlint skill's stand-in script, from a clone of yasb-uxlint beside this repository
PROJECTS = HERE.resolve().parents[1]
PRINT_JSON = (PROJECTS / "yasb-uxlint/plugins/uxlint/skills/yasb-uxlint/assets/print-json.ps1").as_posix()
THEME = "C:/Users/simsrw73/projects/catelier/catelier/themes/avodahrwx.purrlescence"
for folder in (FIX, CASES):
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)

def monitor(id, name, x, w=2560, h=1440, hz=144, main=False, active=True, hdr=False):
    m = {"id": id, "name": name, "connection": "DisplayPort", "active": active, "main": main}
    if active:
        m |= {"hmonitor": zlib.crc32(id.encode()) % 10**9, "position": {"x": x, "y": 0},
              "mode": {"width": w, "height": h, "hz": hz, "rate": hz}, "rotation": 0,
              "hdr": {"supported": hdr, "on": False},
              "modes": [{"width": w, "height": h, "rates": [hz, 60]}, {"width": 1920, "height": 1080, "rates": [60]}],
              "native": {"width": w, "height": h}}
    return m

desk = monitor("CTS1A2B-0001", "Contoso C27", 0, 3840, 2160, 60, main=True, hdr=True)
games = monitor("FAB9C8D-0002", "Fabrikam G32", 3840)
STATES = {
    "two": {"layout": "extend", "monitors": [desk, games]},
    "one": {"layout": "single", "monitors": [desk]},
    "one-off": {"layout": "single", "monitors": [desk, monitor("FAB9C8D-0002", "Fabrikam G32", 0, active=False)]},
    # Two identical monitors, Windows listing the right-hand one first
    "twins": {"layout": "extend", "monitors": [monitor("FAB1111-B", "Fabrikam P27", 2560),
                                               monitor("FAB1111-A", "Fabrikam P27", 0, main=True)]},
    "three-long-names": {"layout": "extend", "monitors": [
        monitor("CTS1A2B-0001", "Contoso UltraWide Professional 34 Curved", 0, 3440, 1440, 100, main=True),
        monitor("FAB9C8D-0002", "Fabrikam Studio Display Reference 27", 3440),
        monitor("WWI7E6F-0003", "Wide World Importers Portable 15", 6000, 1920, 1080, 60)]},
    "pending": {"layout": "extend", "monitors": [desk, games],
                "pending": {"id": "FAB9C8D-0002", "label": "1920 × 1080 at 60 Hz",
                            "deadline": int(time.time() * 1000) + 600_000}},
}
for name, state in STATES.items():
    state.setdefault("pending", None)
    (FIX / f"{name}.json").write_text(json.dumps(state), encoding="utf-8")
# The names you give your monitors in the popup, as the widget keeps them in its data folder
(FIX / "aliases.json").write_text(json.dumps({"CTS1A2B-0001": "Desk", "FAB9C8D-0002": "Games"}, indent=2) + "\n",
                                  encoding="utf-8")

WORDS = {"two": "Two monitors", "one": "One monitor", "one-off": "Two monitors, one turned off",
         "twins": "Two identical monitors, the right one listed first",
         "three-long-names": "Three monitors with long names", "pending": "A change waiting for Keep or Revert",
         "aliases": "Two monitors with aliases",
         "renaming": "Renaming a monitor, its name field open"}

def case(state, theme="default", scheme="dark", edge="top", scale=1, revision=1, situation=None, **extra):
    tag = "default" if theme == "default" else "purr"
    name = f"displays-{situation or state}-{tag}-{scheme}-{edge}-{round(scale * 100)}-r{revision}"
    c = {"name": name, "situation": WORDS[situation or state],
         "addons": {"avodahrwx.displays": "../.."} | ({} if theme == "default" else {"avodahrwx.purrlescence": THEME}),
         "widgets": ["avodahrwx.displays"], "open": "avodahrwx.displays",
         "theme": "default" if theme == "default" else "avodahrwx.purrlescence",
         "scheme": scheme, "edge": edge, "scale": scale, "revision": revision,
         "replace": {"avodahrwx.displays/displays.ps1": PRINT_JSON,
                     "avodahrwx.displays/fake-output.json": f"../fixtures/{state}.json"},
         "wait": 3000} | extra
    (CASES / f"{name}.json").write_text(json.dumps(c, indent=2), encoding="utf-8")

for theme in ("default", "purr"):
    for scheme in ("dark", "light"):
        case("two", theme, scheme)
for edge in ("bottom", "left", "right"):
    case("two", edge=edge)
case("two", scheme="light", edge="left", theme="purr")
for scale in (1.5, 2):
    case("two", scale=scale)
case("two", revision=0)
for state in ("one", "one-off", "twins", "three-long-names", "pending"):
    case(state)
    case(state, theme="purr", scheme="light")
case("two", situation="aliases",
     files={"local/YASB/data/avodahrwx.displays/aliases.json": "../fixtures/aliases.json"},
     expect=[{"widget": "avodahrwx.displays", "eval": "displayState.monitors.map(m => m.alias).join(',')",
              "equals": "Desk,Games"}])
case("two", situation="renaming",
     files={"local/YASB/data/avodahrwx.displays/aliases.json": "../fixtures/aliases.json"},
     actions=[{"widget": "avodahrwx.displays", "eval": "startRename('FAB9C8D-0002')"}],
     expect=[{"widget": "avodahrwx.displays", "eval": "renaming", "equals": "FAB9C8D-0002"}])
case("two", theme="purr", scheme="light", situation="renaming",
     files={"local/YASB/data/avodahrwx.displays/aliases.json": "../fixtures/aliases.json"},
     actions=[{"widget": "avodahrwx.displays", "eval": "startRename('FAB9C8D-0002')"}])
print(len(list(CASES.glob("*.json"))), "cases")
