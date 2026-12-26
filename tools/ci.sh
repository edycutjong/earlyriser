#!/bin/bash
# What continuous integration runs, and what can be run by hand on any Ubuntu 26.04 machine: the workflow only calls
# this. Each step fails on its own.
#
# usage: tools/ci.sh lint | leaks | module [--quick] | programs
#   lint     shell and Python, the licence of every file, each patch under the licence of what it changes
#   leaks    secrets in the files and in the whole history; addresses, home folders and keys in the files
#   module   builds the module with the patches applied, loads it, and runs virtax's own suite on it, the tests our
#            patches add, and the checker (--quick: a part of the suite and 300 schedules, a few minutes)
#   programs builds the module, the storage server and the worker as one set, and runs the tests our patches add to the
#            two programs, those of the storage server that need the module loaded among them
# shellcheck disable=SC2030,SC2031 # a PATH set in one step is not for the next, on purpose
set -euo pipefail
# shellcheck source=common.sh
. "$(dirname "$0")/common.sh"
cd "$root"

gitleaks_version=8.30.1
reuse_version=6.3.0

lint() {
    local files
    if ! command -v shellcheck >/dev/null || ! python3 -c 'import ensurepip' 2>/dev/null; then
        sudo apt-get update -qq
        sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends shellcheck python3-venv >/dev/null
    fi
    mapfile -t files < <(git ls-files '*.sh' install/before-start)
    shellcheck -x "${files[@]}"
    python3 -m unittest discover -s checker
    python3 -m unittest discover -s tools
    python3 -m unittest discover -s bench
    python3 -m compileall -q tools checker bench
    python3 -m venv "$work/venv"
    "$work/venv/bin/pip" install --quiet "reuse==$reuse_version"
    "$work/venv/bin/reuse" lint --quiet || { "$work/venv/bin/reuse" lint; return 1; }
    tools/source.sh
    tools/patch-licences.py
    for patch in checker/planted/*.patch checker/planted/debug/*.patch checker/debug/*.patch; do
        git -C "$source_tree" apply --check "$root/$patch" || die "$patch no longer applies"
    done
    [ -x "$HOME/.cargo/bin/cargo" ] || tools/toolchain.sh
    (
        cd checker
        export PATH="$HOME/.cargo/bin:$PATH" CARGO_TARGET_DIR=$work/checker-target
        cargo clippy --quiet --locked -- -D warnings
        cargo test --quiet --locked
    )
    say "lint: ${#files[@]} shell scripts, the Python tests, licences and patches are fine"
}

leaks() {
    local machine sum archive
    case "$(uname -m)" in
    x86_64) machine=x64 sum=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
    aarch64) machine=arm64 sum=e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080 ;;
    esac
    archive=$work/gitleaks-$gitleaks_version.tar.gz
    mkdir -p "$work/bin"
    [ -f "$archive" ] || curl -fsSL --retry 3 -o "$archive" \
        "https://github.com/gitleaks/gitleaks/releases/download/v$gitleaks_version/gitleaks_${gitleaks_version}_linux_$machine.tar.gz"
    echo "$sum  $archive" | sha256sum --check --quiet
    tar -xzf "$archive" -C "$work/bin" gitleaks
    "$work/bin/gitleaks" git --no-banner --redact --log-opts=--all .
    # What is no secret by its form and still has no business here: a home folder, a private key's path, an address
    # that is not one of documentation, of this machine or of a private network.
    if git grep -nIE '/(Users|home)/[a-z]+/|\.pem\b' -- ':!tools/ci.sh' ':!LICENSES'; then
        die "a home folder or a key's path is in the files above"
    fi
    # These two make a key on the machine they install, where the installer looks for one.
    if git grep -nIE 'id_(rsa|ed25519)' -- ':!tools/ci.sh' ':!emulated/install.sh' ':!tools/one-server.sh'; then
        die "a key's path is in the files above"
    fi
    if git grep -nIoE '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b' -- ':!LICENSES' |
        grep -vE ':(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|0\.0\.0\.0|1\.1\.1\.1|8\.8\.8\.8|192\.0\.2\.|198\.51\.100\.|203\.0\.113\.)'; then
        die "an address is in the files above"
    fi
    say "leaks: none in the files, none in $(git rev-list --all --count) commits"
}

module() {
    local filters=() schedules=2000
    # The parts of the suite that a change to looking pages up would break first, without the long runs.
    if [ "${1:-}" = --quick ]; then
        filters=(bringing:: faults:: layers:: laying:: merge:: reading:: release:: removal::) schedules=300
    fi
    tools/toolchain.sh
    tools/source.sh
    tools/build-module.sh
    checker/lookups.sh
    checker/their-tests.sh --into "$work/ci-their-tests" "${filters[@]}"
    checker/our-tests.sh --into "$work/ci-our-tests"
    checker/run --into "$work/ci-checker" random --schedules "$schedules"
    checker/run --into "$work/ci-checker" late-paths
}

programs() {
    tools/toolchain.sh
    tools/source.sh
    tools/programs-toolchain.sh
    tools/build-module.sh
    # Who a machine's memory comes in for, in what order, and what it used before: the tests our patches add.
    local path=$HOME/.cargo/bin:$work/zig:$PATH
    pushd "$source_tree" >/dev/null
    PATH=$path cargo test --quiet --package virtax-worker --bins -- early_wake used_before
    PATH=$path cargo test --quiet --package virtax-storage --lib -- late:: early::
    PATH=$path cargo test --quiet --package virtax-storage --test engine -- early::
    popd >/dev/null
    install/off-is-stock.sh
    bench/order.sh --into "$work/ci-order"
}

case "${1:-}" in
lint | leaks | programs) "$1" ;;
module) module "${2:-}" ;;
*) die "usage: tools/ci.sh lint | leaks | module [--quick] | programs" ;;
esac
