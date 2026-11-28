#!/usr/bin/env bash
# The lab_tree_sha256 in each results/<run>/stamp.json: sha256 over every file outside results/,
# sorted in the C.UTF-8 locale (the lab VM's locale), first 16 hex characters.
# usage: scripts/tree-hash.sh [dir]   e.g. on a checkout of the first commit
cd "${1:-$(dirname "$0")/..}"
find . -path ./results -prune -o -path ./.git -prune -o -type f -print | LC_ALL=C.UTF-8 sort | xargs sha256sum | sha256sum | cut -c1-16
