#!/usr/bin/env python3
"""Writes the body of the rolling `latest` GitHub release.

The app reads this body to know what's new, so its shape matters:

  - "Build N · sha" must be the first line that says "Build <number>"
    (older Starloom builds take the first match as the newest build).
  - Each build gets a "### Build N · date" heading with one "- " line per
    commit, newest build first. Builds from earlier releases are carried
    over so a phone that skipped a few builds still sees everything since.

Usage: release_notes.py BUILD SHA OLD_BODY_FILE COMMITS_FILE > notes.md
COMMITS_FILE holds one commit subject per line (already filtered).
"""

import datetime
import re
import sys

KEEP_BUILDS = 25
SECTION = re.compile(r"^### Build (\d+)\b.*$", re.M)

HEADER = """\
**PC:** Starloom updates itself. Open it and press **Update** when the pill shows up (or Settings > About > Check for updates). New here? Download `Starloom-Setup.exe` below and run it.

**iPhone:** download `Starloom.ipa` below on your PC, drag it into Sideloadly and press Start. Reinstalling keeps your library.

New to Starloom? The install guide: https://github.com/FTSFrosTy/Starloom/blob/main/docs/INSTALL.md
"""


def old_sections(body: str) -> list[tuple[int, str]]:
    """The '### Build N' sections of the previous release, as (N, text)."""
    marks = list(SECTION.finditer(body))
    out = []
    for i, m in enumerate(marks):
        end = marks[i + 1].start() if i + 1 < len(marks) else len(body)
        text = body[m.start():end].strip()
        # Stop at anything that isn't part of the changelog.
        text = text.split("\n\n---", 1)[0].strip()
        out.append((int(m.group(1)), text))
    return out


def clean(subject: str) -> str:
    s = subject.strip()
    s = re.sub(r"\s+", " ", s)
    return s[:200]


def main() -> None:
    build = int(sys.argv[1])
    sha = sys.argv[2][:7]
    with open(sys.argv[3], encoding="utf-8", errors="replace") as f:
        old_body = f.read()
    with open(sys.argv[4], encoding="utf-8", errors="replace") as f:
        commits = [clean(l) for l in f if l.strip()]

    # Skip noise like merge commits and "wip".
    commits = [c for c in commits if not re.match(r"(?i)^(merge|wip\b|fixup!|squash!)", c)]
    seen = set()
    commits = [c for c in commits if not (c in seen or seen.add(c))][:40]
    if not commits:
        commits = ["Small fixes and rebuild."]

    today = datetime.datetime.now(datetime.timezone.utc).strftime("%b %-d, %Y")
    current = f"### Build {build} · {today}\n" + "\n".join(f"- {c}" for c in commits)

    sections = [current]
    for n, text in old_sections(old_body):
        if n < build and len(sections) < KEEP_BUILDS:
            sections.append(text)

    print(HEADER)
    print(f"Build {build} · {sha}")
    print()
    print("## What's new")
    print()
    print("\n\n".join(sections))


if __name__ == "__main__":
    main()
