#!/bin/bash
# setup-developer-environment.sh: a permanent path to the script of the same
# name in the current debbie generation. See README.md in this directory.
#
# It passes all arguments and the environment to that script:
#   sudo DEV_USER=<user> bash setup-developer-environment.sh --quiet
set -euo pipefail

GENERATION=2026-09-17

HERE="$(cd "$(dirname "$0")" && pwd)"
exec bash "$HERE/../$GENERATION/payload/setup-developer-environment.sh" "$@"
