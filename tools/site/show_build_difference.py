#!/usr/bin/env python3
"""Show what differs between two builds of the site, for each "PATH: line N differs" of site-kit's compare_builds.py.

    python3 -I tools/site/show_build_difference.py PUBLIC_A PUBLIC_B COMPARE_OUTPUT

The determinism check of the site workflow has failed now and then, each time on another page (an RSS feed, a case
page), and never in a local build; compare_builds.py names the line only. This prints, for each, the first differing
characters of that line in both builds, with some context, so that the cause can be seen in the workflow's log.
"""
import pathlib
import re
import sys


def main(a, b, report):
    a, b = pathlib.Path(a), pathlib.Path(b)
    for m in re.finditer(r"^(\S+): line (\d+) differs", pathlib.Path(report).read_text(encoding="utf-8"), re.M):
        rel, n = m[1], int(m[2])
        la = (a / rel).read_text(encoding="utf-8", errors="replace").split("\n")[n - 1]
        lb = (b / rel).read_text(encoding="utf-8", errors="replace").split("\n")[n - 1]
        i = next((k for k in range(min(len(la), len(lb))) if la[k] != lb[k]), min(len(la), len(lb)))
        print(f"== {rel}: line {n}, lengths {len(la)} and {len(lb)}, first difference at character {i}")
        print("first build: ", la[max(0, i - 300):i + 300])
        print("second build:", lb[max(0, i - 300):i + 300])


if __name__ == "__main__":
    main(*sys.argv[1:4])
