#!/usr/bin/env bash

# rex-sessionizer picker.
# Supports multiple work directories and streaming fzf input.

set -euo pipefail

work_dirs=()
work_dirs_provided=false
current=""
list_only=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --work-dir)
            [[ $# -ge 2 ]] || {
                echo "sessionizer: --work-dir requires a directory" >&2
                exit 2
            }
            work_dirs+=("$2")
            work_dirs_provided=true
            shift 2
            ;;
        --current)
            current=$2
            shift 2
            ;;
        --list)
            list_only=true
            shift
            ;;
        *)
            echo "sessionizer: unknown option: $1" >&2
            exit 2
            ;;
    esac
done

# Default work directory.
if ! $work_dirs_provided; then
    work_dirs=("$HOME/work")
fi

# Normalize and validate.
normalized_dirs=()

for dir in "${work_dirs[@]}"; do
    [[ "$dir" == "~/"* ]] && dir="$HOME/${dir#\~/}"
    dir=${dir%/}

    if [[ -d "$dir" ]]; then
        normalized_dirs+=("$dir")
    else
        echo "sessionizer: directory does not exist: $dir" >&2
    fi
done

if [[ ${#normalized_dirs[@]} -eq 0 ]]; then
    echo "sessionizer: no valid work directories found" >&2
    exit 1
fi

work_dirs=("${normalized_dirs[@]}")

# Check whether a directory contains only directories.
# A single filesystem scan replaces the previous two find calls.
has_only_directories() {
    local dir=$1
    local entry
    local has_dir=false

    while IFS= read -r -d '' entry; do
        [[ "$(basename "$entry")" == ".DS_Store" ]] && continue

        if [[ -d "$entry" && ! -L "$entry" ]]; then
            has_dir=true
        else
            return 1
        fi
    done < <(
        find "$dir" -mindepth 1 -maxdepth 1 -print0 2>/dev/null
    )

    [[ "$has_dir" == true ]]
}

# Stream immediate subdirectories.
# Intentionally does not sort: sorting would buffer the entire directory.
subdirectories() {
    find "$1" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null
}

# Stream projects from all configured roots.
get_top_level_directories() {
    local dir

    for dir in "${work_dirs[@]}"; do
        subdirectories "$dir"
    done
}

# Check whether a directory is one of our configured roots.
is_work_root() {
    local dir=$1
    local root

    for root in "${work_dirs[@]}"; do
        [[ "$dir" == "$root" ]] && return 0
    done

    return 1
}

# Find the current session directory.
# Prefer a direct path lookup, avoiding a filesystem scan when the
# session label already contains its full path.
find_current_directory() {
    local label=$1
    local root
    local dir

    [[ -z "$label" ]] && return 0

    local expanded="$label"

    if [[ "$expanded" == "~/"* ]]; then
        expanded="$HOME/${expanded#\~/}"
    fi

    if [[ -d "$expanded" ]]; then
        for root in "${work_dirs[@]}"; do
            case "$expanded/" in
                "$root/"*)
                    printf '%s\n' "$expanded"
                    return
                    ;;
            esac
        done
    fi

    # Backward compatibility with basename-only session labels.
    for root in "${work_dirs[@]}"; do
        while IFS= read -r dir; do
            if [[ "$(basename "$dir")" == "$label" ]]; then
                printf '%s\n' "$dir"
                return
            fi
        done < <(
            find "$root" -mindepth 1 -maxdepth 2 -type d 2>/dev/null
        )
    done
}

# Produce candidates incrementally.
candidates() {
    local current_dir=$1

    {
        if [[ -n "$current_dir" ]]; then
            local parent_dir
            parent_dir=$(dirname "$current_dir")

            if has_only_directories "$current_dir"; then
                subdirectories "$current_dir"

            elif ! is_work_root "$parent_dir" &&
                 has_only_directories "$parent_dir"; then
                subdirectories "$parent_dir"
            fi
        fi

        get_top_level_directories

    } | awk -v current="$current_dir" '
        {
            if ($0 == current) {
                current_found = 1
                next
            }

            if (!seen[$0]++) {
                print
                fflush()
            }
        }

        END {
            if (current != "") {
                print current
                fflush()
            }
        }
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
    [[ -n "$current" ]] && header="Current session: $current"

    local selected

    selected=$(
        candidates "$current_dir" |
            sed "s|^$HOME/||" |
            fzf --header="$header" --prompt="project> "
    ) || true

    [[ -z "$selected" ]] && return

    [[ "$selected" == /* ]] || selected="$HOME/$selected"

    if ! rex do sessionizer_go path="$selected" >/dev/null; then
        echo
        echo "Could not switch to $selected." >&2
        echo "If the error mentions Remote Control, enable it in Rex → Settings → Rex Server." >&2
        read -r -p "Press Enter to close…"
    fi
}

main
