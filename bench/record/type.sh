#!/bin/bash
# What is recorded: the commands below are typed one by one and run for real, in one shell. Nothing is printed that a
# command did not print. Started by session.sh inside asciinema; the machine's id is in $id, and PWD is the top of the repository.
# usage: type.sh wake|kill
# shellcheck disable=SC2016 # the commands are shown as typed, and expanded when they run
set -uo pipefail
b=$'\e[1m' n=$'\e[0m'
run() { # command, seconds to leave its answer on the screen
    printf '%s$%s ' "$b" "$n"; sleep .3
    local i; for ((i = 0; i < ${#1}; i++)); do printf '%s' "${1:i:1}"; sleep .035; done
    sleep .25; printf '\n'; eval "$1"; sleep "${2:-1}"
}
run '. bench/lib.sh' .3
run 'come() { arriving "" | jq -c "{declared, arrived, waiting, unfinished}"; }' .5
# One line each for what must happen while memory is still coming: typed first, then run, so that typing costs no time.
case $1 in
wake)
    run 'phase "$id"' .8
    run 'sudo tools/held.py' 1.2
    run 'vx machine wake "$id" --wait >/dev/null; ask "$id" /; come' 2.5
    run 'all_here >/dev/null; sudo tools/held.py' 1.5
    run 'ask "$id" /all' 3 ;;
kill)
    run 'vx machine wake "$id" --wait >/dev/null; ask "$id" /all & sleep 1; come; sudo systemctl kill --signal=KILL virtax-storage.service' .3
    run 'come' 1.5
    run 'wait' 1.5
    run 'systemctl show virtax-storage.service -p NRestarts -p ActiveState' 3 ;;
esac
