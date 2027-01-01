#!/usr/bin/env bash
# Validate a message or the entire newly reachable revision range.
set -euo pipefail

policy=$(cd "$(dirname "${BASH_SOURCE[0]}")/../governance" && pwd)/commitizen.toml
if (( $# != 2 )); then
    echo "Usage: $0 --message-file FILE | --range BASE..HEAD | --title TITLE" >&2
    exit 2
fi
result=0
case "$1" in
    --message-file) cz --config "$policy" check --commit-msg-file "$2" || result=$? ;;
    --range) cz --config "$policy" check --rev-range "$2" || result=$? ;;
    --title)
        if [[ "$2" == *$'\n'* || "$2" == *$'\r'* ]]; then
            echo "The PR title must be a single line." >&2
            exit 78
        fi
        cz --config "$policy" check --message "$2" || result=$?
        ;;
    *) exit 2 ;;
esac

# Commitizen 4.20.1 distinguishes invalid messages from runtime errors.
case "$result" in
    14|32) exit 78 ;;
    *) exit "$result" ;;
esac
