#!/bin/bash
# M5 and acceptance A14: the same wake with and without the record of the pages used at earlier wakes, from one saved
# state made with bench/prepare.sh --record. Takes first-answer.sh's arguments but --sides.
#
# usage: bench/second-wake.sh --name SERIES --machine NAME --workload web|db|all [--runs 20] [--url URL] [--seed 1]
exec "$(dirname "$0")/first-answer.sh" "$@" --sides ours,record
