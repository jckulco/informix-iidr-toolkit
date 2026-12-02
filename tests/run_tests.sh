#!/usr/bin/env bash
# Ejecuta todas las pruebas: sintaxis, shellcheck (si existe), unitarias e integración (simulador).
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
rc=0
echo "== bash -n"; for f in scripts/*.sh scripts/lib/*.sh tests/*.sh tests/fakeifx/*.sh; do bash -n "$f" || rc=1; done
if command -v shellcheck >/dev/null; then echo "== shellcheck"; shellcheck -x -e SC2034 -S warning scripts/*.sh scripts/lib/*.sh || rc=1; fi
echo "== unitarias";    bash tests/test_unit.sh        || rc=1
echo "== integración";  bash tests/test_integration.sh || rc=1
echo "== chcclp";       bash tests/test_chcclp.sh      || rc=1
(( rc == 0 )) && echo "TODO OK" || echo "HAY FALLOS"
exit $rc
