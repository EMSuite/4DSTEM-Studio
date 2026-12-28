#!/usr/bin/env python3
"""A hint, not a gate: names calls that iPadOS does not have, outside `#if os(macOS)`, before a Mac builds the iPad app.

    tools/lint/ipad_calls.py [<base>]

With a base commit it looks at the lines added since then (a pull request's lint job: `HEAD^1` of the merge commit), without one at every line. Swift
files only, tests left out. It prints GitHub warnings and always exits 0: the iPad build decides, and a stand-in of the same name is fine. The list is
what the compiler refused when both apps were built for iPad (the trial of 28 December 2026). The source is tools/lint/ in EMSuite/EMSuite.
"""
import pathlib
import re
import subprocess
import sys

CALLS = re.compile(r"""
    \bimport\ (?:AppKit|Cocoa|IOKit\S*)\b
  | \bNS(?:Alert|App|Application\w*|Bezier\w*|Color|Cursor|Event|Font|GraphicsContext|Hosting\w+|Image|Menu\w*|Mutable\w*Style|OpenPanel|OpenSavePanel\w*
          |Pasteboard\w*|Point|Rect|Responder|SavePanel|Screen|Size|Sound|View\w*|Window\w*|Workspace)\b
  | \.(?:pointerStyle|on(?:Move|Exit|Delete|Copy|Cut)Command|onModifierKeysChanged|alternatingRowBackgrounds|windowToolbarStyle|defaultLaunchBehavior)\b
  | \.(?:checkbox|radioGroup|withSecurityScope|homeDirectoryForCurrentUser)\b
  | \b(?:HSplitView|VSplitView|MoveCommandDirection|proc_pid_rusage)\b
  | \bProcess\(\)
""", re.VERBOSE)
MAC, PAD = re.compile(r"os\(macOS\)|canImport\(AppKit\)"), re.compile(r"os\(iOS\)|canImport\(UIKit\)")
TEXT = re.compile(r'"(?:\\.|[^"\\])*"|//.*')


def only_on_mac(condition):
    """(the branch, its #else): whether each is compiled for the Mac alone. A condition with `||` says nothing."""
    if "||" in condition:
        return False, False
    mac, pad = MAC.search(condition), PAD.search(condition)
    if mac:
        return (False, True) if "!" + mac[0] in condition else (True, False)
    if pad:
        return (True, False) if "!" + pad[0] in condition else (False, True)
    return False, False


def found(source):
    """(line number, call) of each call outside a branch for the Mac alone."""
    branches, comment = [], False
    for number, line in enumerate(source.splitlines(), 1):
        line = TEXT.sub("", line)
        if comment or "/*" in line:
            comment = "*/" not in line
            continue
        if word := re.match(r"\s*#(if|elseif|else|endif)\b(.*)", line):
            if word[1] == "if":
                branches.append(only_on_mac(word[2]))
            elif branches:
                last = branches.pop()
                if word[1] == "else":
                    branches.append((last[1], False))
                elif word[1] == "elseif":
                    branches.append(only_on_mac(word[2]))
        elif not any(mac for mac, _ in branches):
            yield from ((number, call[0].strip()) for call in CALLS.finditer(line))


def git(*words):
    return subprocess.run(["git", *words], check=True, capture_output=True, text=True).stdout


def added(base, path):
    """The numbers of the lines `path` gained since `base`."""
    lines = set()
    for start, count in re.findall(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", git("diff", "-U0", base, "HEAD", "--", path), re.MULTILINE):
        lines.update(range(int(start), int(start) + int(count or 1)))
    return lines


def main(base=None):
    paths = git("diff", "--name-only", "--diff-filter=d", base, "HEAD", "--", "*.swift") if base else git("ls-files", "*.swift")
    for path in paths.splitlines():
        if re.search(r"Tests/|^Package\.swift$|^tools/|^QuickLook/", path):
            continue
        new = added(base, path) if base else None
        for number, call in found(pathlib.Path(path).read_text(encoding="utf-8")):
            if new is None or number in new:
                print(f"::warning file={path},line={number},title=Not on iPad::{call} is not in iPadOS; guard it with #if os(macOS) or give the iPad its own way")


if __name__ == "__main__":
    main(*sys.argv[1:2])
