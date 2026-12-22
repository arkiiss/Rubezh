#!/bin/sh
set -eu
cd -- "$(dirname -- "$0")"
JAVA_COMMAND=${JAVA_COMMAND:-java}
SWIPL=${SWIPL:-swipl}
export SWIPL
if ! command -v "$JAVA_COMMAND" >/dev/null 2>&1 || ! command -v "$SWIPL" >/dev/null 2>&1; then
    printf '%s\n' 'Install Java 17+ and SWI-Prolog, then run ./start.sh again.' >&2
    exit 1
fi
exec "$JAVA_COMMAND" -cp 'lib/*' rubezh.Server
