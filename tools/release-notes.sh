#!/bin/bash
# The text of a release, from the commits since the last version tag.
#
# usage: tools/release-notes.sh VERSION
# Run it before VERSION is tagged. Links go to VERSION, so they keep showing what was released.
set -euo pipefail

version=${1:?usage: tools/release-notes.sh VERSION}
repository=${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-edycutjong/earlyriser}
cd "$(git rev-parse --show-toplevel)"
last=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
range=${last:+$last..}HEAD
subjects=$(git log --no-merges --format='%s (%h)' "$range")

# section TITLE TYPES: the commits whose first type is one of TYPES, newest first
section() {
    local lines
    lines=$(grep -E "^($2)(\([^)]+\))?(, [a-z]+)*!?: " <<<"$subjects" | sed -E 's/^[^:]+: /- /' || true)
    [ -z "$lines" ] || printf '## %s\n\n%s\n\n' "$1" "$lines"
}

release=$(sed -n 's/^VIRTAX_RELEASE=//p' virtax.version)
printf 'Early Riser lets a sleeping virtax machine answer before its memory has arrived. For **virtax %s**.\n\n' "$release"
if [ -n "$last" ]; then
    if git diff --quiet "$last" HEAD -- patches; then
        printf 'The patches are the same as in %s.\n\n' "$last"
    else
        printf 'The patches changed since %s.\n\n' "$last"
    fi
fi
section 'New' 'feat'
section 'Fixed' 'fix|perf'
section 'Tests and measuring' 'bench|checker|results'
section 'Documents' 'docs'
printf 'See recorded wakes [replayed in your browser](https://earlyriser.edycu.dev/demo/).\n\n'
printf 'How long until the first answer, on a server of its own: [the times and every run](%s/blob/%s/results/server/README.md).\n\n' "$repository" "$version"
printf '## Before you use it\n\n'
printf -- '- [What does not work, and what is not known](%s/blob/%s/docs/limits.md)\n' "$repository" "$version"
printf -- '- [Build and install](%s/blob/%s/README.md#-getting-started)\n' "$repository" "$version"
printf -- '- [Runs on real virtax machines, with their logs](%s/blob/%s/results/live/README.md)\n\n' "$repository" "$version"
printf '`earlyriser-patches-%s.tar.gz` has the patches with their licences; `SHA256SUMS` has its checksum.\n' "$version"
[ -z "$last" ] || printf '\n**Every change:** %s/compare/%s...%s\n' "$repository" "$last" "$version"
