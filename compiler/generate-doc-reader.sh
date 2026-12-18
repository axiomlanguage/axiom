#!/usr/bin/env bash
set -euo pipefail
exec "$(dirname "$0")/generate-reader.sh" doc-scanner "$@"
