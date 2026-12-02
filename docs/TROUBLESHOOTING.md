# Solución de problemas

Revise siempre la bitácora: `/var/log/informix-toolkit/install_*.log` y el log del motor `$INFORMIXDIR/tmp/online.log`.

| Síntoma | Causa probable | Solución |
|---|---|---|
| `No se encontró el medio de instalación` | `MEDIA_DIR` incorrecto | Ajuste `MEDIA_DIR` o `IDS_MEDIA`; use `--plan` para ver qué detecta |
| Varios candidatos de medio/licencia (ambiguo) | Más de un `.tar`/`.zip` | Defina `IDS_MEDIA` / `LIC_MEDIA` |
| `Edición '' distinta de EXPECTED_EDITION` | La licencia no se aplicó o el build no tiene sufijo | Revise `apply_license.sh`; confirme con `onstat -V`; use `LICENSE_MODE=auto` si no aplica |
| `El edition installer falló` | JVM ausente/incompatible o permisos | Instale una JVM; reintente con `apply_license.sh --force`; `KEEP_STAGE=yes` para inspeccionar |
| `oninit` falla: permisos de chunk | Chunk no 660 o dueño distinto | `fix_permissions` los corrige; no cambie dueño a mano |
| `onconfig ... too secure` | Modo 600 | `chmod 660` (el toolkit ya lo hace) |
| Usuarios remotos no autentican | `oninit` sin setuid root | `chmod 6755 $INFORMIXDIR/bin/oninit; chown root:informix` (verify lo detecta) |
| Puerto ocupado en preflight | Otro servicio | Cambie `PORT` o libere el puerto |
| `error 206` / bases ausentes tras reinicio | Motor reinicializado | Nunca use `--force-reinit` con datos; restaure desde archive |
| `Se requiere --yes` | Operación destructiva sin confirmación | Añada `--yes` solo si está seguro |
| Verificación: tablas sin PK | IIDR requiere clave de replicación | Defina PK o configure clave en la suscripción |
| `ALTER TABLE` falla en tabla replicada | Full-row logging activo | `configure_cdc.sh --fullrowlogging off`, DDL, `on` |
| `ss` no existe | Host mínimo | El toolkit recurre a `/proc/net/tcp`; instale `iproute` si lo desea |
| `LISTEN_ADDR` en loopback | IIDR remoto no conecta | Use `LISTEN_ADDR=auto` o la IP y abra el firewall |
| Instalación OK pero código 3 | La verificación final reportó FAIL | Ejecute `verify_cdc_readiness.sh` y corrija cada FAIL |

Para reportar un problema adjunte la bitácora (no contiene contraseñas) y la salida de `install_informix_1210.sh --plan`.
