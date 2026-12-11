#!/usr/bin/env bash
#
# rex-sessionizer picker. Started by init.lua in a floating terminal; see
# that file for the Lua side.
#
#   sessionizer.sh [--work-dir DIR]... [--current LABEL]
#   sessionizer.sh [--work-dir DIR]... [--current LABEL] --list
#
# --work-dir may be given more than once; it defaults to ~/work. Work dirs
# that don't exist are skipped with a warning, and it is an error if none do.
# LABEL is the current session's label: its directory as an absolute or ~/
# path, as init.lua labels the sessions it creates.
#
# What it does:
# - Lists the directories inside each work dir in a fuzzy picker (fzf), each
#   work dir's sorted case-insensitively, in the order the work dirs are given
# - Hands the chosen directory to Rex with `rex do sessionizer_go`, which
#   creates or finds the session and asks the app to show it (this needs
#   Remote Control on in Rex → Settings → Rex Server)
# - Puts the current session's directory last, for easy switching back
#
# Nested projects:
# - If the current project holds only directories (no files), those are
#   listed first
# - Otherwise, if its parent holds only directories and isn't a work dir, the
#   parent's directories (the current project's siblings) are listed first
# - The work dirs' own directories always follow
#
# Example:
#   ~/work/
#   ├── project1/
#   └── project2/
#       ├── project2-fe/
#       └── project2-be/
#
#   In project1:      project2, project1
#   In project2:      project2-be, project2-fe, project1, project2
#   In project2-fe:   project2-be, project1, project2, project2-fe
#
# --list prints the candidates in picker order, one absolute path per line,
# and exits. The native picker (picker = "native" in init.lua) lists these in
# Rex's command palette; it also helps with debugging.

set -euo pipefail

work_dirs=()
current=""
list_only=false

usage_error() {
    echo "sessionizer: $1" >&2
    exit 2
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --work-dir)
            [[ $# -ge 2 ]] || usage_error "--work-dir requires a directory"
            work_dirs+=("$2")
            shift 2
            ;;
        --current)
            [[ $# -ge 2 ]] || usage_error "--current requires a session label"
            current=$2
            shift 2
            ;;
        --list)
            list_only=true
            shift
            ;;
        *)
            usage_error "unknown option: $1"
            ;;
    esac
done

[[ ${#work_dirs[@]} -gt 0 ]] || work_dirs=("$HOME/work")

# Expand ~/, drop a trailing slash, and skip the work dirs that don't exist.
existing=()
for dir in "${work_dirs[@]}"; do
    [[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
    dir=${dir%/}
    if [[ -d $dir ]]; then
        existing+=("$dir")
    else
        echo "sessionizer: work dir is not a directory: $dir" >&2
    fi
done

if [[ ${#existing[@]} -eq 0 ]]; then
    echo "sessionizer: none of the work dirs is a directory" >&2
    exit 1
fi
work_dirs=("${existing[@]}")

# Whether a directory holds at least one directory and nothing else, not
# counting .DS_Store. A symlink counts as a file.
has_only_directories() {
    local entry has_dir=false
    while IFS= read -r -d '' entry; do
        [[ ${entry##*/} == .DS_Store ]] && continue
        [[ -d $entry && ! -L $entry ]] || return 1
        has_dir=true
    done < <(find "$1" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    $has_dir
}

# The directories inside a directory, sorted case-insensitively.
subdirectories() {
    find "$1" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -f
}

is_work_dir() {
    local root
    for root in "${work_dirs[@]}"; do
        [[ $1 == "$root" ]] && return 0
    done
    return 1
}

# The current session's directory: its label as a path, when that is a
# directory inside one of the work dirs. Prints nothing otherwise.
find_current_directory() {
    local dir=$1 root
    [[ $dir == "~/"* ]] && dir="$HOME/${dir#\~/}"
    [[ -n $dir && -d $dir ]] || return 0
    for root in "${work_dirs[@]}"; do
        if [[ $dir == "$root"/?* ]]; then
            printf '%s\n' "$dir"
            return
        fi
    done
}

# The candidates in picker order: the nested projects, the work dirs'
# directories, then the current directory, if it was among them.
candidates() {
    local current_dir=$1 root
    {
        if [[ -n $current_dir ]]; then
            local parent_dir=${current_dir%/*}
            if has_only_directories "$current_dir"; then
                subdirectories "$current_dir"
            elif ! is_work_dir "$parent_dir" && has_only_directories "$parent_dir"; then
                subdirectories "$parent_dir"
            fi
        fi
        for root in "${work_dirs[@]}"; do
            subdirectories "$root"
        done
    } | awk -v current="$current_dir" '
        $0 == current { found = 1; next }
        !seen[$0]++
        END { if (found) print current }
    '
}

main() {
    local current_dir
    current_dir=$(find_current_directory "$current")

    if $list_only; then
        candidates "$current_dir"
        return
    fi

    local header="Switch project"
    [[ -n $current ]] && header="Current session: $current"

    # fzf shows paths under the home directory relative to it.
    local selected
    selected=$(
        candidates "$current_dir" |
            awk 'BEGIN { home = ENVIRON["HOME"] "/" }
                 index($0, home) == 1 { $0 = substr($0, length(home) + 1) }
                 { print }' |
            fzf --header="$header" --prompt="project> "
    ) || true

    [[ -z $selected ]] && return
    [[ $selected == /* ]] || selected="$HOME/$selected"

    # shellcheck disable=SC1010
    if ! rex do sessionizer_go path="$selected" >/dev/null; then
        echo
        echo "Could not switch to $selected." >&2
        echo "If the error above mentions Remote Control, turn it on in Rex → Settings → Rex Server." >&2
        read -r -p "Press Enter to close…"
    fi
}

main
