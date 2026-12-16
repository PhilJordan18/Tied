#!/usr/bin/env python3
"""Replaces what looks like a key or a credential by `[redacted]`.

Usage: python3 tool/ci/redact.py < cli.log
The Supabase CLI prints local keys and database URLs. A value is recognised
by its shape, not by a word on the line: an error such as "duplicate key
value violates unique constraint" must stay readable.
"""
import re, sys

SHAPES = re.compile('|'.join((
    r'eyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+){1,2}',   # JWT
    r'\bsb_[a-z]+_[A-Za-z0-9_-]{8,}',                     # publishable and secret keys
    r'\b[a-z][a-z0-9+.-]*://[^\s/@"\']+:[^\s/@"\']+@[^\s"\']*',  # URL with a password
    r'\b[A-Za-z0-9+/_-]{32,}={0,2}',                      # any long opaque value
)))


def redact(text):
    return SHAPES.sub('[redacted]', text)


if __name__ == '__main__':
    sys.stdout.write(redact(sys.stdin.read()))
