#!/bin/bash
# The version the commits since the last version tag ask for, or nothing when they ask for none.
#
# usage: tools/next-version.sh
#   feat: …                                      a new minor version
#   fix: …, perf: …, bench: …, checker: …        a new patch version
#   feat!: … (any type), BREAKING CHANGE: …      a new major version; a minor one while the version is 0.x
#   anything else                                none
# A type may name a part: fix(module): … . Of two types, as in "bench, ci: …", the first counts. The first version is v0.1.0, whatever the messages say.
set -euo pipefail

last=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
if [ -z "$last" ]; then
    echo v0.1.0
    exit 0
fi
subjects=$(git log --format=%s "$last..HEAD")
bodies=$(git log --format=%b "$last..HEAD")
IFS=. read -r major minor patch <<<"${last#v}"

if grep -qE '^[a-z]+(\([^)]+\))?(, [a-z]+)*!: ' <<<"$subjects" || grep -qE '^BREAKING[ -]CHANGE: ' <<<"$bodies"; then
    if [ "$major" -gt 0 ]; then
        echo "v$((major + 1)).0.0"
    else
        echo "v0.$((minor + 1)).0"
    fi
elif grep -qE '^feat(\([^)]+\))?(, [a-z]+)*: ' <<<"$subjects"; then
    echo "v$major.$((minor + 1)).0"
elif grep -qE '^(fix|perf|bench|checker)(\([^)]+\))?(, [a-z]+)*: ' <<<"$subjects"; then
    echo "v$major.$minor.$((patch + 1))"
fi
