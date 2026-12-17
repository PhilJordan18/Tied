#!/usr/bin/env python3
"""Replaces what looks like a key or a credential by `[redacted]`.

Usage: python3 tool/ci/redact.py < cli.log
The Supabase CLI prints local keys and database URLs. A value is recognised
by its shape or by the label right before it, not by a word on the line: an
error such as "duplicate key value violates unique constraint", a migration
file name or a table name must stay readable.
"""
import re, sys

B64 = '[A-Za-z0-9+/]'
SHAPES = re.compile('|'.join((
    r'eyJ[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+){1,2}',   # JWT
    r'\bsb_[a-z]+_[A-Za-z0-9_-]{8,}',                     # publishable and secret keys
    r'\b[a-z][a-z0-9+.-]*://[^\s/@"\']+:[^\s/@"\']+@[^\s"\']*',  # URL with a password
    r'\b[0-9A-Fa-f]{32,}\b',                              # long hexadecimal value
    # Long base64 value: a digit, an upper and a lower case letter, and no
    # underscore or hyphen, so a migration or a table name is never one.
    r'\b(?=%s*[0-9])(?=%s*[A-Z])(?=%s*[a-z])%s{32,}={0,2}' % (B64, B64, B64, B64),
)))

# A value announced by its label, whatever its shape: `JWT secret: x`,
# `"SECRET_KEY":"x"`, `password=x`. The label is followed at once by `:`, `=`
# or a table bar, so "duplicate key value violates" is not one.
LABELLED = re.compile(
    r'((?:secret|key|password|token)[\w ]{0,20}["\']?\s*[:=|│]\s*["\']?)([^\s"\',}|│]+)',
    re.I)


def redact(text):
    return LABELLED.sub(lambda match: match.group(1) + '[redacted]', SHAPES.sub('[redacted]', text))


if __name__ == '__main__':
    sys.stdout.write(redact(sys.stdin.read()))
