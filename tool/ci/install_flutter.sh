#!/usr/bin/env bash
# Installs the pinned Flutter SDK. Usage: install_flutter.sh VERSION COMMIT DEST
# The tag is cloned, then the commit is checked: a tag can be moved, a commit cannot.
set -euo pipefail

version="$1"
commit="$2"
dest="$3"

if [ ! -x "$dest/bin/flutter" ]; then
  rm -rf "$dest"
  git clone --quiet --depth 1 --branch "$version" https://github.com/flutter/flutter.git "$dest"
fi

actual="$(git -C "$dest" rev-parse HEAD)"
if [ "$actual" != "$commit" ]; then
  echo "::error::Flutter $version is at commit $actual, expected $commit."
  exit 1
fi

echo "$dest/bin" >> "$GITHUB_PATH"
