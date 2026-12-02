# Arquitectura y decisiones de diseño

## Estructura

```
config/toolkit.conf.example   configuración
scripts/lib/common.sh         biblioteca (registro, configuración, validación, utilidades Informix, medios)
scripts/*.sh                  comandos (instalar, licencia, CDC, verificar, conexión, demo, desinstalar)
sql/                          esquema y semilla de demostración
tests/                        unitarias, integración, simulador de Informix
docs/                         documentación
```

```
install_informix_1210.sh
 ├─ common.sh (load_config → validate_config)
 ├─ fase 6  → apply_license.sh --no-restart
 ├─ fase 10 → configure_cdc.sh --role $ROLE
 └─ fase 12 → verify_cdc_readiness.sh
```

Los scripts hijos se invocan con `TK_CHILD=1` para no duplicar la bitácora.

## Principios

1. **Idempotencia**: cada fase comprueba el estado (marcas `.toolkit_initialized`, `.toolkit_license_*`, existencia de espacios/bases).
2. **Seguridad por defecto**: contraseñas aleatorias (24 hex) en archivo 600; bitácora 600 sin secretos ni ANSI;
   `.conf` rechazado si es escribible por otros; entradas validadas por lista blanca; nombres SQL nunca se interpolan sin validar.
3. **Nada destructivo sin confirmar**: `--force-reinit`, `delete-all` y `uninstall --all` exigen `--yes` o TTY interactivo.
4. **Fallar pronto y explicar**: `set -Eeuo pipefail`, trampa de error con línea y comando, mensajes con la acción correcta.
5. **Observable**: `--plan`, códigos de salida documentados, verificador independiente.

## Requisitos del motor que se imponen (y por qué)

| Regla | Motivo |
|---|---|
| Chunks 660, dueño `informix` | Informix rechaza otros modos |
| `onconfig` ≠ 600, sin escritura mundial | "too secure"/inseguro |
| Directorio de archive 700 | `ontape` lo exige |
| `oninit` 6755 `root:informix` | Autenticar usuarios remotos |
| `INFORMIXDIR` y `etc` sin escritura de grupo | "path is not trusted" |
| `DYNAMIC_LOGS 2`, `BACKUPLOGS=Y` | Evitar bloqueo por logs llenos |
| `onmode -wf` para `SBSPACENAME`/`DBSPACETEMP` | Cambio en caliente |

## Pruebas y límites

`tests/fakeifx/fakeifx.py` imita `oninit`, `onstat`, `onmode`, `onspaces`, `ontape`, `dbaccess` y `onclean`, valida las mismas
precondiciones (permisos, orden) y abre un puerto TCP real. Con él, `tests/test_integration.sh` recorre instalación, idempotencia,
reinicio, licencia, CDC, demo, verificación en rojo y desinstalación (136 aserciones).

**Límites**: el simulador no reproduce el motor real (rendimiento, mensajes exactos, instalador IBM, JVM) ni IIDR.
Nunca se ejecutó el toolkit contra medios reales de IBM. Trate la primera ejecución en un host de laboratorio como parte de la validación.
