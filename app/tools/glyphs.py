#!/usr/bin/env python3
"""NavFit's own icon set: one glyph per measure and per tab, in one style.

Each glyph is a single-weight rounded line on a 24 by 24 grid, drawn to sit inside a ring or a
rounded tile. This script writes them into Glyphs/Glyphs.xcassets as template vector images (the
app and the widget colour them), and can draw a labelled contact sheet of all of them.

  python3 tools/glyphs.py                      # write the asset catalog
  python3 tools/glyphs.py --sheet out.svg      # also write a contact sheet (render it with rsvg-convert)
"""
import json
import pathlib
import sys

STROKE = 1.8

# name: (label on the sheet, colour family, SVG body)
GLYPHS = {
    # The three scores and the tabs
    "recovery": ("Recovery", "violet", '<path d="M19 12a7 7 0 1 1-2.05-4.95"/><path d="M17.6 3.6v3.9h-3.9"/><path d="M9.2 12.4l2 2 3.6-4"/>'),
    "strain": ("Strain", "green", '<path d="M12 21c-3.9 0-6.5-2.6-6.5-6 0-3.5 2.6-5.5 3.5-9 1.5 1.5 2.3 3 2.4 4.6C12.6 9 13.6 7.5 14 6c2.6 2.4 4.5 5.3 4.5 9 0 3.4-2.6 6-6.5 6z"/>'),
    "sleep": ("Sleep", "blue", '<path d="M19.5 14.6A8 8 0 1 1 9.4 4.5a6.4 6.4 0 0 0 10.1 10.1z"/>'),
    "last-night": ("Last night", "violet", '<path d="M17 15.6A7 7 0 1 1 8.4 7a5.6 5.6 0 0 0 8.6 8.6z"/><path d="M17.5 3.5v4M15.5 5.5h4"/>'),
    "tab-health": ("Health tab", "violet", '<path d="M12 4a8 8 0 1 1-8 8"/><path d="M12 6.8A5.2 5.2 0 1 1 6.8 12"/><path d="M12 9.6a2.4 2.4 0 1 1-2.4 2.4"/>'),
    "tab-workouts": ("Workouts tab", "green", '<circle cx="12" cy="13.5" r="7"/><path d="M12 13.5V10"/><path d="M10 3.5h4M12 3.5v3"/><path d="M17.6 7.4l1.4-1.4"/>'),
    "tab-settings": ("Settings tab", "blue", '<path d="M4.5 7.5h8M18 7.5h1.5M4.5 16.5h1.5M11.5 16.5h8"/><circle cx="15.2" cy="7.5" r="2.4"/><circle cx="8.8" cy="16.5" r="2.4"/>'),
    # Sleep and recovery
    "hrv": ("Heart rate variability", "violet", '<path d="M3 12.5h3.2l1.8-5 3.2 10 2.4-7.5 1.8 4.5H21"/>'),
    "resting-hr": ("Resting heart rate", "violet", '<path d="M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.2a4.2 4.2 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z"/><path d="M9.2 12h5.6"/>'),
    "stress": ("Time stressed", "gold", '<path d="M4 16.5a8 8 0 0 1 16 0"/><path d="M12 16.5l3.8-4.8"/><path d="M6.5 12.2l1 .8M12 8.5v1.2M17.5 12.2l-1 .8"/>'),
    "breathing": ("Breathing rate", "violet", '<path d="M3.5 9.5h9.5a2.6 2.6 0 1 0-2.6-2.6"/><path d="M3.5 13.5h13a2.6 2.6 0 1 1-2.6 2.6"/><path d="M3.5 17.5h5"/>'),
    "oxygen": ("Blood oxygen", "violet", '<circle cx="9" cy="14" r="4"/><circle cx="16.5" cy="7.5" r="2.6"/><circle cx="17" cy="16.5" r="1.6"/>'),
    "temperature": ("Wrist temperature", "violet", '<path d="M10 13.6V5.5a2 2 0 0 1 4 0v8.1a3.6 3.6 0 1 1-4 0z"/><path d="M12 16.5v-6"/>'),
    "sleep-stages": ("Sleep stages", "blue", '<path d="M3.5 7.5h4v5h4v-3h4v7h4v-4h1"/>'),
    "bed": ("Time in bed", "blue", '<path d="M3.5 6.5v12M3.5 15h17v3.5M20.5 15v-2.6a3 3 0 0 0-3-3h-6.3V15"/><circle cx="7.4" cy="11.6" r="1.9"/>'),
    "fell-asleep": ("Fell asleep", "blue", '<path d="M3.5 18.5h17"/><path d="M17 15a5 5 0 0 0-10 0"/><path d="M14 4.5h4l-4 4.5h4"/>'),
    "woke": ("Woke", "blue", '<path d="M3.5 18.5h17"/><path d="M7 15a5 5 0 0 1 10 0"/><path d="M12 4v4.5M9.8 6.2L12 4l2.2 2.2"/>'),
    "latency": ("Time to fall asleep", "blue", '<path d="M7.5 3.5h9M7.5 20.5h9"/><path d="M8.5 3.5c0 4.6 7 4.4 7 8.5s-7 3.9-7 8.5M15.5 3.5c0 4.6-7 4.4-7 8.5s7 3.9 7 8.5"/>'),
    "rem": ("REM sleep", "violet", '<path d="M2.8 12s3.4-5.6 9.2-5.6 9.2 5.6 9.2 5.6-3.4 5.6-9.2 5.6S2.8 12 2.8 12z"/><circle cx="12" cy="12" r="2.5"/>'),
    "deep": ("Deep sleep", "blue", '<path d="M3.5 6.8c2.8-1.9 5.7-1.9 8.5 0s5.7 1.9 8.5 0M3.5 11.2c2.8-1.9 5.7-1.9 8.5 0s5.7 1.9 8.5 0"/><path d="M12 14.2v6.3M9.6 18.1l2.4 2.4 2.4-2.4"/>'),
    "heart-dip": ("Heart rate dip", "violet", '<path d="M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.2a4.2 4.2 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z"/><path d="M8 10.6l2.6 3.2 1.6-1.4 3.8 2.6"/>'),
    "feel": ("How you feel", "gold", '<circle cx="12" cy="12" r="8.4"/><path d="M8.7 14.3c1.8 1.7 4.8 1.7 6.6 0"/><path d="M9.3 9.6v.6M14.7 9.6v.6"/>'),
    # Activity
    "steps": ("Steps", "green", '<rect x="5" y="4" width="5.4" height="9.2" rx="2.7"/><path d="M5.8 16.4h3.8v1.8a1.9 1.9 0 0 1-3.8 0z"/><rect x="13.6" y="2.8" width="5.4" height="9.2" rx="2.7"/><path d="M14.4 15.2h3.8V17a1.9 1.9 0 0 1-3.8 0z"/>'),
    "workout": ("Workout", "green", '<path d="M7 7.5v9M4.5 10v4M17 7.5v9M19.5 10v4M7 12h10"/>'),
    "oura-activity": ("Oura activity", "green", '<path d="M12 4a8 8 0 1 0 8 8"/><path d="M12 4a8 8 0 0 1 8 8" stroke-dasharray="0.1 3.4"/><circle cx="12" cy="12" r="2.6"/>'),
    "energy": ("Active energy", "green", '<path d="M13.2 3L5.8 13.4h6L10.8 21l7.4-10.4h-6z"/>'),
    "exercise": ("Exercise minutes", "green", '<circle cx="12" cy="12" r="8.2"/><path d="M12 7.6V12l3 2"/>'),
    "stand": ("Stand hours", "green", '<circle cx="12" cy="4.8" r="1.9"/><path d="M12 8.6v6.6M12 15.2l-2.6 5.3M12 15.2l2.6 5.3M8 10.8l4-1.4 4 1.4"/>'),
    "distance": ("Distance", "green", '<circle cx="6" cy="18" r="2"/><path d="M8 18h6.5a3 3 0 0 0 0-6h-5a3 3 0 0 1 0-6H16"/><circle cx="18" cy="6" r="2"/>'),
    "flights": ("Flights climbed", "green", '<path d="M4 19.5h4v-4h4v-4h4v-4h4"/>'),
    "walking-hr": ("Walking heart rate", "green", '<path d="M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.2a4.2 4.2 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z"/><path d="M7.8 12.2h1.8l1.2-2 1.8 4 1.2-2h2.4"/>'),
    "daylight": ("Time in daylight", "gold", '<circle cx="12" cy="12" r="3.6"/><path d="M12 3v2.2M12 18.8V21M3 12h2.2M18.8 12H21M5.6 5.6l1.6 1.6M16.8 16.8l1.6 1.6M5.6 18.4l1.6-1.6M16.8 7.2l1.6-1.6"/>'),
    # Food
    "tab-food": ("Food tab", "gold", '<path d="M7.5 3v5.5a2.5 2.5 0 0 0 5 0V3M10 3v18"/><path d="M16.5 21V3c2 1.6 3 4.2 3 7.8h-3"/>'),
    "breakfast": ("Breakfast", "gold", '<path d="M5 10h11v4a5 5 0 0 1-5 5h-1a5 5 0 0 1-5-5z"/><path d="M16 11.5h1.5a2 2 0 0 1 0 4H16"/><path d="M9 3.5c-1 1 1 2 0 3.5M12.5 3.5c-1 1 1 2 0 3.5"/>'),
    "lunch": ("Lunch", "gold", '<path d="M3.5 11.5h17a8.5 8.5 0 0 1-17 0z"/><path d="M8.5 20.5h7"/><path d="M10 8.5c0-2 2-2 2-4M14 8.5c0-2 2-2 2-4"/>'),
    "dinner": ("Dinner", "gold", '<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="4.5"/>'),
    "snack": ("Snack", "gold", '<path d="M12 7.6c-2-1.5-7-1.5-7 4.6 0 4 2.5 8 5 8 1 0 1.3-.5 2-.5s1 .5 2 .5c2.5 0 5-4 5-8 0-6.1-5-6.1-7-4.6z"/><path d="M12 7.6c0-2 1-3.6 2.6-4.1"/>'),
    "protein": ("Protein", "gold", '<path d="M14.5 4A5.5 5.5 0 0 1 20 9.5c0 3-2.5 5.5-5.5 5.5-1 0-2-.3-2.8-.8l-3.2 3.2a2 2 0 1 1-2.6 2.6 2 2 0 1 1-2.6-2.6l3.2-3.2A5.5 5.5 0 0 1 14.5 4z"/>'),
    "calories": ("Calories", "gold", '<path d="M12 18.5c-2.8 0-4.5-1.9-4.5-4.3 0-2.6 2-4 2.6-6.7 1.1 1.1 1.7 2.2 1.8 3.4.5-1 1.2-2.1 1.5-3.2 1.9 1.8 3.1 3.9 3.1 6.5 0 2.4-1.7 4.3-4.5 4.3z"/><path d="M5 21h14"/>'),
    # Strength workouts
    "play": ("Start set", "green", '<path d="M8 5.5v13l10-6.5z"/>'),
    "tick": ("Done", "green", '<path d="M5 12.5l4.5 4.5L19 7.5"/>'),
    "link": ("Superset link", "green", '<path d="M10.5 13.5a3.8 3.8 0 0 0 5.4 0l2.7-2.7a3.8 3.8 0 0 0-5.4-5.4l-1 1"/><path d="M13.5 10.5a3.8 3.8 0 0 0-5.4 0l-2.7 2.7a3.8 3.8 0 0 0 5.4 5.4l1-1"/>'),
    "plus": ("Add", "green", '<path d="M12 5v14M5 12h14"/>'),
    "minus": ("Less", "green", '<path d="M5 12h14"/>'),
    "more": ("More", "green", '<circle cx="6" cy="12" r="0.9"/><circle cx="12" cy="12" r="0.9"/><circle cx="18" cy="12" r="0.9"/>'),
    "close": ("Close", "green", '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11"/>'),
    "next": ("Next field", "green", '<path d="M4.5 12h15M13.5 6l6 6-6 6"/>'),
    "backspace": ("Delete digit", "green", '<path d="M9 5.5h10.5v13H9L3.5 12z"/><path d="M11.8 9.6l4.8 4.8M16.6 9.6l-4.8 4.8"/>'),
    "chevron-right": ("Open", "green", '<path d="M9.5 6l6 6-6 6"/>'),
    "chevron-down": ("Lower", "green", '<path d="M6 9.5l6 6 6-6"/>'),
    "record": ("Personal record", "gold", '<path d="M8 4.5h8v4.2a4 4 0 0 1-8 0z"/><path d="M8 6.2H5.6a2.4 2.4 0 0 0 2.6 2.9M16 6.2h2.4a2.4 2.4 0 0 1-2.6 2.9"/><path d="M12 12.7v3.6M8.5 19.5h7M9.8 19.5l.6-3.2h3.2l.6 3.2"/>'),
    "last-time": ("Last time", "green", '<path d="M4.6 12a7.4 7.4 0 1 0 2.2-5.3"/><path d="M4.6 4v3.6h3.6"/><path d="M12 8v4.2l2.8 1.8"/>'),
    "progress": ("Progress", "green", '<path d="M4 19.5h16"/><path d="M5 15.5l4.5-4.5 3.5 3 6-6.5"/><path d="M15 7.5h4v4"/>'),
    "trash": ("Delete", "green", '<path d="M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 13h9l1-13"/>'),
    "copy": ("Copy", "green", '<rect x="8.5" y="8.5" width="11" height="11" rx="2.5"/><path d="M15.5 8.5V6.5a2 2 0 0 0-2-2h-7a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h2"/>'),
    "edit": ("Edit", "green", '<path d="M14.8 5.2l4 4L9 19H5v-4z"/>'),
    "flag": ("Finish", "green", '<path d="M6 21V4"/><path d="M6 4.5h11l-2.5 4 2.5 4H6"/>'),
    "search": ("Search", "green", '<circle cx="11" cy="11" r="6"/><path d="M15.5 15.5L20 20"/>'),
    "plan": ("Plan", "green", '<rect x="5" y="4" width="14" height="16.5" rx="2.5"/><path d="M9 3v2.5h6V3"/><path d="M8.5 10.5h7M8.5 14h7M8.5 17.5h4"/>'),
    "rest": ("Rest", "blue", '<path d="M7.5 3.5h9M7.5 20.5h9"/><path d="M8.5 3.5c0 4.6 7 4.4 7 8.5s-7 3.9-7 8.5M15.5 3.5c0 4.6-7 4.4-7 8.5s7 3.9 7 8.5"/>'),
    # The Watch
    "heart": ("Heart rate", "violet", '<path d="M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.2a4.2 4.2 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z"/>'),
    "pause": ("Pause", "green", '<path d="M8.5 5.5v13M15.5 5.5v13"/>'),
    "skip": ("Skip exercise", "green", '<path d="M5.5 6l7 6-7 6z"/><path d="M18.5 5.5v13"/>'),
    "stop": ("End workout", "green", '<rect x="6" y="6" width="12" height="12" rx="2.5"/>'),
    "watch": ("Apple Watch", "green", '<rect x="6.5" y="6" width="11" height="12" rx="3"/><path d="M9 6l.6-2.5h4.8L15 6M9 18l.6 2.5h4.8L15 18"/><path d="M12 9.6v2.6l1.6 1"/>'),
    # Body and fitness
    "vo2max": ("VO2 max", "green", '<path d="M12 3.8v7.4M12 11.2l-2.6 2M12 11.2l2.6 2"/><path d="M9.2 7.4C6.2 8 4.2 12.6 4.2 16.6c0 2.2 1.6 3.3 3.4 2.6l1.6-.7z"/><path d="M14.8 7.4c3 .6 5 5.2 5 9.2 0 2.2-1.6 3.3-3.4 2.6l-1.6-.7z"/>'),
    "hr-recovery": ("Heart rate recovery", "green", '<path d="M12 20s-7.5-4.6-7.5-10.2A4.2 4.2 0 0 1 12 7.2a4.2 4.2 0 0 1 7.5 2.6C19.5 15.4 12 20 12 20z"/><path d="M12 9.6v5.4M9.8 12.8l2.2 2.2 2.2-2.2"/>'),
    "weight": ("Weight", "blue", '<rect x="4" y="4" width="16" height="16" rx="4.5"/><path d="M8.2 10.4a4.4 4.4 0 0 1 7.6 0"/><path d="M12 10.4l1.4-2.2"/>'),
    "body-fat": ("Body fat", "blue", '<path d="M12 3.5c3 4 6 7.2 6 10.6a6 6 0 0 1-12 0C6 10.7 9 7.5 12 3.5z"/><path d="M9.4 14.6a2.6 2.6 0 0 0 2.6 2.6"/>'),
    "lean-mass": ("Lean mass", "blue", '<circle cx="12" cy="4.8" r="2"/><path d="M6.5 9h11l-2.6 5.2.6 5.8h-7l.6-5.8z"/>'),
}

COLOURS = {"blue": "#4876ED", "violet": "#9275D5", "green": "#36A47C", "gold": "#D08A4E"}


def svg(body: str, colour: str = "#000000", size: int = 24) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" '
            f'stroke="{colour}" stroke-width="{STROKE}" stroke-linecap="round" stroke-linejoin="round">{body}</svg>\n')


def write_catalog(root: pathlib.Path) -> None:
    catalog = root / "Glyphs" / "Glyphs.xcassets"
    catalog.mkdir(parents=True, exist_ok=True)
    (catalog / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for name, (_, _, body) in GLYPHS.items():
        folder = catalog / f"glyph-{name}.imageset"
        folder.mkdir(exist_ok=True)
        (folder / f"{name}.svg").write_text(svg(body))
        contents = {
            "images": [{"filename": f"{name}.svg", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
            "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
        }
        (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def write_sheet(path: pathlib.Path) -> None:
    """Every glyph inside a ring of its colour on the dark background, with its name under it."""
    columns, cell, top = 7, 228, 120
    rows = (len(GLYPHS) + columns - 1) // columns
    width, height = columns * cell, top + rows * cell + 30
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">',
             f'<rect width="{width}" height="{height}" fill="#121419"/>',
             '<text x="40" y="70" fill="#FFFFFF" font-family="Helvetica Neue, Helvetica, Arial" font-size="34" font-weight="600">NavFit icons</text>',
             '<text x="270" y="70" fill="#9AA0AA" font-family="Helvetica Neue, Helvetica, Arial" font-size="22">one rounded line, coloured by the measure&#8217;s family</text>']
    for i, (name, (label, family, body)) in enumerate(GLYPHS.items()):
        col, row = i % columns, i // columns
        cx, cy = col * cell + cell / 2, top + row * cell + 82
        colour = COLOURS[family]
        parts.append(f'<circle cx="{cx}" cy="{cy}" r="62" fill="{colour}" fill-opacity="0.14"/>')
        parts.append(f'<circle cx="{cx}" cy="{cy}" r="62" fill="none" stroke="{colour}" stroke-opacity="0.55" stroke-width="5"/>')
        parts.append(f'<g transform="translate({cx - 36},{cy - 36}) scale(3)" fill="none" stroke="{colour}" stroke-width="{STROKE}" '
                     f'stroke-linecap="round" stroke-linejoin="round">{body}</g>')
        parts.append(f'<text x="{cx}" y="{cy + 104}" fill="#E6E8EC" text-anchor="middle" font-family="Helvetica Neue, Helvetica, Arial" font-size="19">{label}</text>')
    parts.append("</svg>")
    path.write_text("\n".join(parts) + "\n")


if __name__ == "__main__":
    repo = pathlib.Path(__file__).resolve().parent.parent
    write_catalog(repo)
    if "--sheet" in sys.argv:
        write_sheet(pathlib.Path(sys.argv[sys.argv.index("--sheet") + 1]))
    print(f"{len(GLYPHS)} glyphs written")
