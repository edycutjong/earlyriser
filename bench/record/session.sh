#!/bin/bash
# Records two terminal sessions on a real virtax server: OUT/wake.cast, a cold wake, and OUT/kill.cast, the storage
# server killed while the machine waits for memory. Run it from the top of the repository, after bench/live.sh or bench/prepare.sh made the machine.
#
# usage: EARLYRISER_BENCH_SERVER=yes bench/record/session.sh --machine live --out DIR [--takes 3]
#   Needs asciinema 3.2.1 on the PATH (asciicast files: asciinema play FILE), vx's environment, and the built set (install/build.sh).
#   Each take starts from the saved state, cold. The takes are numbered, and the first good one is copied to NAME.cast: not the fastest.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
machine="" out="" takes=3
while [ $# -gt 0 ]; do case "$1" in --machine) machine=$2 ;; --out) out=$2 ;; --takes) takes=$2 ;; *) sed -n '2,9p' "$0"; exit 1 ;; esac; shift 2; done
[ -n "$machine" ] && [ -n "$out" ] || { sed -n '2,9p' "$0"; exit 1; }
[ -f bench/lib.sh ] || { echo "run it from the top of the repository" >&2; exit 1; }
[ "$(asciinema --version)" = "asciinema 3.2.1" ] || { echo "asciinema 3.2.1 is needed" >&2; exit 1; }
mkdir -p "$out"; out=$(cd "$out" && pwd)
# shellcheck source=/dev/null
. bench/lib.sh
server_only
# shellcheck disable=SC2034 # lib.sh reads URL
URL="" id=$(id_of "$machine"); export id
sudo true

take() { # name
    restore_state; side ours; drop_caches; cold || die "this start is not cold"
    if [ "$1" = wake ]; then [ "$(phase "$id")" = hibernated ] || die "the machine is not asleep"; fi
    # 80 columns and 15 rows, to be read when shown small. No other variable of this shell is written into the file.
    asciinema rec --quiet --headless --return --window-size 80x15 --capture-env TERM --title "virtax, a real wake" \
        --output-format asciicast-v2 --command "bash '$here/type.sh' $1" "$2"
}
good() { # name, file: is it a recording of what its name says?
    local text; text=$(asciinema convert --overwrite --output-format txt "$2" /dev/stdout)
    if grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}' <<<"${text//127.0.0.1/}" || grep -qE '/home/|/root|@[a-z0-9-]+\.' <<<"$text"; then echo "$2 shows an address or a home folder" >&2; return 1; fi
    grep -qE '^pages [0-9]+ wrong 0 ' <<<"$text" || return 1
    case $1 in
    wake) grep -qx here <<<"$text" && grep -qE '"unfinished":[1-9]' <<<"$text" ;;
    kill) # waited for at the kill, and still not whole at the look after it
        grep -qE '"waiting":[1-9]' <<<"$text" && [ "$(grep -cE '"unfinished":[1-9]' <<<"$text")" -ge 2 ] ;;
    esac
}
for name in wake kill; do
    for n in $(seq "$takes"); do
        take "$name" "$out/$name-take-$n.cast" || true
        vx machine stop "$id" --force --wait >/dev/null 2>&1 || true
        if good "$name" "$out/$name-take-$n.cast"; then cp "$out/$name-take-$n.cast" "$out/$name.cast"; note "$name.cast: take $n"; break; fi
        [ "$n" -lt "$takes" ] || { echo "no good take of $name in $takes" >&2; exit 1; }
    done
done
