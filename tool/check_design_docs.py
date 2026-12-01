#!/usr/bin/env python3
"""Checks docs/design: links, anchors, images, board names and issue numbers.

Usage: python3 tool/check_design_docs.py [--issues] [--canvas path/to/canvas.json]
  --issues  also checks with `gh` that every #n is an open issue of the repository
  --canvas  also compares the board table of handoff.md with a canvas index
"""
import json, os, re, subprocess, sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'docs', 'design')
FILES = ['handoff.md', 'notes.md', 'tokens.md']
errors = []


def slug(heading):
    s = re.sub(r'[`*_]', '', heading.strip().lower())
    s = re.sub(r'[^\w\- ]', '', s)
    return s.replace(' ', '-')


texts = {f: open(os.path.join(ROOT, f), encoding='utf-8').read() for f in FILES}
anchors = {f: {slug(h) for h in re.findall(r'^#{1,6} (.+)$', t, re.M)} for f, t in texts.items()}
used_images, issues, links = set(), set(), 0

for f, t in texts.items():
    for target in re.findall(r'\]\(([^)\s]+)\)', t):
        if target.startswith('http'):
            continue
        links += 1
        path, _, frag = target.partition('#')
        if path.startswith('screens/') and path.endswith('.png'):
            used_images.add(path[len('screens/'):])
        full = os.path.normpath(os.path.join(ROOT, path)) if path else None
        if full and not os.path.exists(full):
            errors.append('%s: missing target %s' % (f, target))
        if frag:
            name = os.path.basename(path) if path else f
            if name in anchors and frag not in anchors[name]:
                errors.append('%s: missing anchor %s' % (f, target))
    issues |= {int(n) for n in re.findall(r'(?<![\w/&])#(\d{1,3})\b', t)}

on_disk = {n for n in os.listdir(os.path.join(ROOT, 'screens')) if n.endswith('.png')}
for n in sorted(on_disk - used_images):
    errors.append('image not referenced: %s' % n)

rows = re.findall(r'^\| [^|]+ \| `([\w-]+)` \| ([^|]+) \|', texts['handoff.md'], re.M)
boards = {b: title.strip() for b, title in rows}
for b in set(re.findall(r'`((?:HF|WF\d|Proto|Dir[AB])-[\w-]+|Main|Scenario|Adaptation)`', ''.join(texts.values()))):
    if b not in boards:
        errors.append('board not in the table of handoff.md: %s' % b)

if '--canvas' in sys.argv:
    cv = json.load(open(sys.argv[sys.argv.index('--canvas') + 1], encoding='utf-8'))
    excluded = {p['id'] for p in cv['pages'] if p['id'] == 'bonus'}
    canvas = {k[:-len('.dc.html')]: v['title'] for k, v in cv['boards'].items() if v.get('page') not in excluded}
    for b in sorted(set(canvas) ^ set(boards)):
        errors.append('board differs between canvas and table: %s' % b)
    for b in sorted(set(canvas) & set(boards)):
        if canvas[b] != boards[b]:
            errors.append('title differs for %s: %r / %r' % (b, canvas[b], boards[b]))
    print('canvas: %d boards compared' % len(canvas))

if '--issues' in sys.argv:
    out = subprocess.run(['gh', 'issue', 'list', '--state', 'all', '--limit', '500', '--json', 'number,state'],
                         capture_output=True, text=True, check=True).stdout
    state = {i['number']: i['state'] for i in json.loads(out)}
    for n in sorted(issues):
        if state.get(n) != 'OPEN':
            errors.append('#%d is %s' % (n, state.get(n, 'not an issue')))
    print('issues: %d numbers checked with gh' % len(issues))

print('files: %d, relative links: %d, images on disk: %d, referenced: %d, boards in table: %d, issue numbers: %d'
      % (len(FILES), links, len(on_disk), len(used_images), len(boards), len(issues)))
print('issues cited: ' + ' '.join('#%d' % n for n in sorted(issues)))
for e in errors:
    print('ERROR ' + e)
print('RESULT: %s' % ('FAIL (%d)' % len(errors) if errors else 'OK'))
sys.exit(1 if errors else 0)
