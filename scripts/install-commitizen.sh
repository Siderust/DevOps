#!/usr/bin/env bash
# Install Commitizen into a dedicated virtual environment and print its bin path.
set -euo pipefail

if (( $# != 1 )); then
    echo "Usage: $0 VENV" >&2
    exit 2
fi
python3 -m venv "$1"
requirements="$(dirname "${BASH_SOURCE[0]}")/../requirements-commitizen.txt"
"$1/bin/python" -m pip --disable-pip-version-check install -r "$requirements" >&2
(cd "$1/bin" && pwd)
