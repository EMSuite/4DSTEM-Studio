#!/usr/bin/env python3
"""A hint, not a gate: names calls that iPadOS 26 does not have, where the iPad app would compile them, before a Mac builds it.

    tools/lib/ipad_calls.py [<base>]

With a base commit it looks at the lines added since then (a pull request's lint job: `HEAD^1` of the merge commit; a file that only moved has none),
without one at every line. Swift files only; `Package.swift` and the folders of tests, `tools/` and `QuickLook/` are left out. It prints GitHub
warnings, the first ten of which GitHub shows on the pull request, and the whole list in the job's summary. It exits 0 whatever it finds and also when
it cannot look: the iPad build decides, and a stand-in of the same name is fine.

The list began with what the compiler refused when both apps were built for iPad (the trial of 28 December 2026) and holds names that Apple's
documentation does not give for iPadOS 26 (a later one may have them: `copyable`, from 27). It is not complete. It does not see an old call that loses
its `#if os(macOS)`, a file that moves from the tests into the app, or the code after a regular expression with a quotation mark or `/*` in it.
The source is tools/lint/ in EMSuite/EMSuite; `sync.sh` there puts the copy into a repo's tools/lib/.
"""
import os
import pathlib
import re
import subprocess
import sys

CALLS = re.compile(r"""
    \bimport\ (?:AppKit|Cocoa)\b
  | \bNS(?:Alert|App|Appearance|Application\w*|Bezier\w*|BitmapImageRep|Button|Color|Control|Cursor|Event|Font|GraphicsContext|Hosting\w+|Image|Menu\w*
          |OpenPanel|OpenSavePanel\w*|Panel|Pasteboard\w*|Point|Rect|Responder|RunningApplication|SavePanel|Screen|SegmentedControl|Size|Slider|Sound
          |TextField|TrackingArea|\w*View|View\w*|Window\w*|Workspace)\b
  | \.(?:pointerStyle|on(?:Move|Exit|Delete|Copy|Cut|Paste)Command|copyable|onModifierKeysChanged|alternatingRowBackgrounds)\b
  | \.(?:windowStyle|windowToolbarStyle|defaultLaunchBehavior|checkbox|radioGroup|withSecurityScope|homeDirectoryForCurrentUser)\b
  | \b(?:HSplitView|VSplitView|MenuBarExtra|MoveCommandDirection|proc_pid_rusage)\b
  | ^\s*Settings(?=\s*\{) | \bWindow(?=\() | \bProcess\(\)
""", re.VERBOSE)
SHOWN = 10


def code(source):
    """`source` with its comments and the words of its strings blanked, line for line; code in `\\( )` stays."""
    out, i = [], 0
    within = []   # what is open: (closing, escape) of a string, or the number of open parentheses of an interpolation

    def blank(end):
        nonlocal i
        out.append(re.sub(r"[^\n]", " ", source[i:end]))
        i = max(end, i + 1)
    while i < len(source):
        top = within[-1] if within else None
        if isinstance(top, tuple):
            closing, escape = top
            if source.startswith(escape + "(", i):
                within.append(1)
                blank(i + len(escape) + 1)
            elif source.startswith(escape, i):
                blank(i + len(escape) + 1)
            elif source.startswith(closing, i) or (source[i] == "\n" and '"""' not in closing):
                within.pop()
                blank(i + (1 if source[i] == "\n" else len(closing)))
            else:
                blank(i + 1)
        elif source.startswith("//", i):
            end = source.find("\n", i)
            blank(len(source) if end < 0 else end)
        elif source.startswith("/*", i):
            depth, end = 1, i + 2
            while depth and (mark := re.compile(r"/\*|\*/").search(source, end)):
                depth, end = depth + (1 if mark[0] == "/*" else -1), mark.end()
            blank(len(source) if depth else end)
        elif quote := re.compile(r'(#*)("""|")').match(source, i):
            within.append((quote[2] + quote[1], "\\" + quote[1]))
            blank(quote.end())
        else:
            if top:
                within[-1] += {"(": 1, ")": -1}.get(source[i], 0)
                if not within[-1]:
                    within.pop()
            out.append(source[i])
            i += 1
    return "".join(out)


def on_ipad(condition):
    """What the condition of an `#if` is for the iPad app: True, False, or None where the build decides (`DEBUG`, `canImport(…)`)."""
    known = {"os(iOS)": True, "canImport(UIKit)": True, "canImport(AppKit)": False, "canImport(Cocoa)": False, "true": True, "false": False,
             "targetEnvironment(macCatalyst)": False}
    words = re.findall(r"&&|\|\||!|\w+\s*\([^()]*\)|\w+|\(|\)", condition)

    def one():
        word = words.pop(0) if words else ""
        if word == "!":
            value = one()
            return None if value is None else not value
        if word == "(":
            value = either()
            if words:
                words.pop(0)
            return value
        word = re.sub(r"\s", "", word)
        return known.get(word, False if word.startswith("os(") else None)

    def both():
        values = [one()]
        while words[:1] == ["&&"]:
            words.pop(0)
            values.append(one())
        return False if False in values else None if None in values else True

    def either():
        values = [both()]
        while words[:1] == ["||"]:
            words.pop(0)
            values.append(both())
        return True if True in values else None if None in values else False
    return either()


def found(source):
    """(line number, call) of each call in code the iPad app would compile."""
    branches = []   # of each open `#if`: (this branch is left out on iPad, one before it was certainly taken)
    for number, line in enumerate(code(source).split("\n"), 1):
        if word := re.match(r"\s*#(if|elseif|else|endif)\b(.*)", line):
            if word[1] != "if":
                if not branches:
                    continue
                _, taken = branches.pop()
            else:
                taken = False
            if word[1] != "endif":
                here = True if word[1] == "else" else on_ipad(word[2])
                branches.append((taken or here is False, taken or here is True))
        elif not any(out for out, _ in branches):
            yield from ((number, call[0].strip()) for call in CALLS.finditer(line))


def git(*words):
    return subprocess.run(["git", *words], check=True, capture_output=True).stdout.decode("utf-8", "surrogateescape")


def changed(base):
    """(path, numbers of the lines it gained since `base`) of each Swift file, a moved one compared with where it was."""
    words = git("diff", "--name-status", "-z", "-M", "--diff-filter=d", base, "HEAD", "--", "*.swift").split("\0")
    while len(words) > 1:
        paths = [words.pop(1) for _ in range(2 if words[0][0] in "RC" else 1)]
        words.pop(0)
        lines = set()
        for start, count in re.findall(r"^@@ -\S+ \+(\d+)(?:,(\d+))? @@", git("diff", "-U0", "-M", base, "HEAD", "--", *paths), re.MULTILINE):
            lines.update(range(int(start), int(start) + int(count or 1)))
        yield paths[-1], lines


def hints(base=None):
    """(path, line number, call), in the order of the files."""
    for path, lines in changed(base) if base else ((path, None) for path in git("ls-files", "-z", "*.swift").split("\0") if path):
        if re.search(r"Tests/|^Package\.swift$|^tools/|^QuickLook/", path) or not os.path.exists(path):
            continue
        for number, call in found(pathlib.Path(path).read_text(encoding="utf-8", errors="replace")):
            if lines is None or number in lines:
                yield path, number, call


def main(base=None):
    try:
        os.chdir(git("rev-parse", "--show-toplevel").strip())   # the paths below count from there
        all_hints = list(hints(base))
        for path, number, call in all_hints:
            print(f"::warning file={path},line={number},title=Not on iPad::{call} is not in iPadOS 26; guard it with #if os(macOS) or give the iPad its own way")
        if len(all_hints) > SHOWN:
            print(f"{len(all_hints)} hints; GitHub shows {SHOWN} of them on the pull request, the job's summary has all")
        if all_hints and (summary := os.environ.get("GITHUB_STEP_SUMMARY")):
            with open(summary, "a", encoding="utf-8", errors="replace") as file:
                file.write(f"### Not on iPad: {len(all_hints)}\n\n" + "".join(f"- `{path}:{number}` {call}\n" for path, number, call in all_hints))
    except Exception as problem:   # a hint never turns a check red
        print(f"::notice title=iPad hint::not looked at: {type(problem).__name__}: {problem}")


if __name__ == "__main__":
    main(*sys.argv[1:2])
