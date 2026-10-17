#!/usr/bin/env python3
"""Print the [Unreleased] notes, or move them under a version heading.

    release-changelog.py notes            # body of [Unreleased]; fails without '- ' items
    release-changelog.py cut X.Y.Z DATE   # [Unreleased] -> ## [X.Y.Z] - DATE; no-op if already cut
"""
import sys
from pathlib import Path

HEAD = '## [Unreleased]\n'


def split(text):
    before, rest = text.split(HEAD, 1)
    body, sep, after = rest.partition('\n## ')
    return before, body.strip(), sep + after


def main(args, path=Path(__file__).resolve().parents[1] / 'CHANGELOG.md'):
    text = path.read_text()
    before, body, after = split(text)
    if args[0] == 'notes':
        if not any(line.startswith('- ') for line in body.splitlines()):
            raise SystemExit('Write release notes under [Unreleased] in CHANGELOG.md')
        print(body)
    elif args[0] == 'cut':
        version, date = args[1], args[2]
        if f'\n## [{version}]' in text or not body:
            return
        path.write_text(f'{before}{HEAD}\n## [{version}] - {date}\n\n{body}\n{after}')
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main(sys.argv[1:])
