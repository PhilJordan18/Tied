#!/usr/bin/env python3
"""Decides the single `ci-ok` result from the results of every other job.

Usage: NEEDS='<toJSON(needs)>' python3 tool/ci/ci_ok.py
Green: `changes` succeeded and every other job succeeded or was skipped.
Red: any job failed (a timeout is a failure) or was cancelled, or `changes`
did not succeed. A run that did not finish is never read as green.
"""
import json, os, sys

ACCEPTED = ('success', 'skipped')


def verdict(needs):
    problems = []
    changes = needs.get('changes', {}).get('result')
    if changes != 'success':
        problems.append('changes: %s' % changes)
    for name in sorted(needs):
        result = needs[name].get('result')
        if name != 'changes' and result not in ACCEPTED:
            problems.append('%s: %s' % (name, result))
    return problems


if __name__ == '__main__':
    needs = json.loads(os.environ['NEEDS'])
    for name in sorted(needs):
        print('%-10s %s' % (name, needs[name].get('result')))
    problems = verdict(needs)
    for problem in problems:
        print('::error::%s' % problem)
    sys.exit(1 if problems else 0)
