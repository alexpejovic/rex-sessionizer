#!/usr/bin/env bash
# Checks the picker's directory list and order against a fixture. Needs only
# bash and find; Rex isn't involved.
#
#   bash test/list_test.sh

set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
script=$root/sessionizer.sh

tmp=$(mktemp -d "${TMPDIR:-/tmp}/rex-sessionizer-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
w=$tmp/work
o=$tmp/other
mkdir -p "$w/project1" "$w/project2/project2-fe" "$w/project2/project2-be" "$w/zeta" "$o/Beta" "$o/alpha"
touch "$w/project1/README.md" "$w/project2/project2-fe/package.json" "$w/project2/.DS_Store"

failed=0

# Run the script with HOME at the fixture, listing paths relative to it.
list() {
    HOME=$tmp "$script" "$@" --list 2>/dev/null | sed "s|^$tmp/||"
}

# check LABEL "SCRIPT ARGS" EXPECTED...
check() {
    local label=$1 args=$2
    shift 2
    local expected got
    expected=$(printf '%s\n' "$@")
    # The arguments are split on spaces on purpose; the fixture has none.
    # shellcheck disable=SC2086
    got=$(list $args)
    if [[ $got == "$expected" ]]; then
        echo "ok   $label"
    else
        echo "FAIL $label"
        # sed indents every line of the lists below, not just the first.
        # shellcheck disable=SC2001
        { echo "  expected:"; sed 's/^/    /' <<<"$expected"
          echo "  got:";      sed 's/^/    /' <<<"$got"; }
        failed=1
    fi
}

W="--work-dir $w"
check "no current session"       "$W"                                 work/project1 work/project2 work/zeta
check "current session last"     "$W --current $w/project1"           work/project2 work/zeta work/project1
check "subprojects first"        "$W --current $w/project2"           work/project2/project2-be work/project2/project2-fe work/project1 work/zeta work/project2
check "siblings first"           "$W --current $w/project2/project2-fe" work/project2/project2-be work/project1 work/project2 work/zeta work/project2/project2-fe
check "a ~/ label"               "$W --current ~/work/project1"        work/project2 work/zeta work/project1
check "unknown session"          "$W --current $w/nosuch"              work/project1 work/project2 work/zeta
check "a basename label isn't a path" "$W --current project1"          work/project1 work/project2 work/zeta
check "a work dir isn't current" "$W --current $w"                     work/project1 work/project2 work/zeta
check "the default work dir"     ""                                    work/project1 work/project2 work/zeta
check "work dirs in order, each sorted ignoring case" \
                                 "$W --work-dir $o --current $o/alpha" work/project1 work/project2 work/zeta other/Beta other/alpha
check "a missing work dir is skipped" \
                                 "--work-dir $tmp/nosuch --work-dir $o" other/alpha other/Beta

if HOME=$tmp "$script" --work-dir "$tmp/nosuch" --list >/dev/null 2>&1; then
    echo "FAIL no work dir that exists is an error"; failed=1
else
    echo "ok   no work dir that exists is an error"
fi

if HOME=$tmp "$script" --work-dir "$w" --current >/dev/null 2>&1; then
    echo "FAIL --current without a label is an error"; failed=1
else
    echo "ok   --current without a label is an error"
fi

exit $failed
