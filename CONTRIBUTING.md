# Contribuir

1. Abra un *issue* describiendo el cambio o el error (adjunte bitácora sin secretos).
2. Haga un *fork* y una rama por cambio.
3. Estilo: Bash con `set -Eeuo pipefail`, funciones pequeñas, mensajes en español, validar toda entrada, nada de `eval` sobre datos externos.
4. Antes de enviar: `sudo bash tests/run_tests.sh` debe terminar en `TODO OK` (incluye `bash -n` y `shellcheck`).
5. Cambios de comportamiento: actualice `docs/`, `config/toolkit.conf.example` y `CHANGELOG.md`.
6. Si añade una precondición del motor, replíquela en `tests/fakeifx/fakeifx.py` y cubra el caso positivo y el negativo.
7. Nunca incluya medios, licencias, credenciales ni datos de clientes.

Al contribuir acepta publicar su aportación bajo la licencia MIT del proyecto.
