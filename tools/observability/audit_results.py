#!/usr/bin/env python3
"""Summarise raw campaign TSVs without changing or reclassifying records."""
import argparse
import collections
import csv
import pathlib
import re
import sys

csv.field_size_limit(sys.maxsize)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('directories', type=pathlib.Path, nargs='+')
args = parser.parse_args()
digests = collections.defaultdict(list)
print('# Campaign audit\n')
print('Counts below describe recorded statuses; errors and checks require review.\n')
for directory in args.directories:
    print(f'## {directory.name}\n')
    print('| File | Cases | Status counts | Inconsistent assumptions |')
    print('| --- | ---: | --- | ---: |')
    for path in sorted(directory.glob('*.tsv')):
        with path.open(encoding='utf-8', newline='') as stream:
            rows = [row for row in csv.DictReader(stream, delimiter='\t')
                    if row.get('idx') != '0']
        counts = collections.Counter(row.get('status', '') for row in rows)
        statuses = ', '.join(f'{status}: {count}' for status, count in sorted(counts.items()))
        inconsistent = sum('Assumption is inconsistent' in row.get('note', '') for row in rows)
        print(f'| {path.name} | {len(rows)} | {statuses} | {inconsistent} |')
        if path.name.startswith('G_groebner'):
            for row in rows:
                match = re.search(r'\bsha=([0-9a-f]+)', row.get('note', ''))
                if row.get('status') == 'verified' and match:
                    digests[row['case']].append((path.name, match.group(1)))
    print()
print('## Gröbner basis digests\n')
print('Matching digests are corroboration, not a proof of equality of ideals.\n')
print('| Case | Verified records | Distinct recorded digests |')
print('| --- | ---: | ---: |')
for case, entries in sorted(digests.items()):
    if len(entries) > 1:
        safe_case = case.replace('|', r'\|')
        print(f'| {safe_case} | {len(entries)} | {len({digest for _, digest in entries})} |')
