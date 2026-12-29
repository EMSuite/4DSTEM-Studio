"""Prints why UI journeys failed, for a run whose result bundle nobody can open (GitHub keeps it as an artifact): the failure texts, what
the queried element looked like, and what the app's main thread was doing when it did not answer.

    xcrun xcresulttool get test-results summary --path ui.xcresult --format json | ui-failures.py <folder of ui-screenshots.sh>
"""

import json
import sys
from pathlib import Path

LINES = 120  # of a text attachment, enough for the app's own frames under AppKit's; the rest is in the artifact


def main_thread(spindump: str) -> list[str]:
    """The lines from the app's main thread on; the dump's first lines when the app is not in it."""
    lines = spindump.splitlines()
    app = next((i for i, line in enumerate(lines) if line.startswith("Process:") and "4DSTEM" in line), 0)
    at = next((i for i in range(app, len(lines)) if "com.apple.main-thread" in lines[i]), app)
    return lines[at:]


def report(summary: dict, folder: Path) -> list[str]:
    failures = summary.get("testFailures") or []
    red = {f.get("testIdentifierString") for f in failures}
    out = [f"ui: FAILED {f.get('testIdentifierString') or f.get('testName')}: {f.get('failureText')}" for f in failures]
    manifest = folder / "manifest.json"
    for test in json.loads(manifest.read_text()) if manifest.is_file() else []:
        if red and test.get("testIdentifier") not in red:
            continue  # a passing journey keeps texts of its own
        for item in test.get("attachments", []):
            name, file = item.get("suggestedHumanReadableName", ""), folder / item.get("exportedFileName", "")
            if file.suffix != ".txt" or not file.is_file():
                continue
            text = file.read_text(errors="replace")
            lines = main_thread(text) if name.startswith("Spindump") else text.splitlines()
            out += [f"ui: {test.get('testIdentifier')}, {name}:"] + [f"    {line[:240]}" for line in lines[:LINES]]
    return out


if __name__ == "__main__":
    try:
        summary = json.load(sys.stdin)
    except ValueError as error:
        print(f"ui: the result bundle's summary could not be read ({error})")
        summary = {}
    print("\n".join(report(summary, Path(sys.argv[1]))))
