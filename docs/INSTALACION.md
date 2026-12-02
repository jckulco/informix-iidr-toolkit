# Instalación paso a paso

## 1. Requisitos

| Elemento | Requisito |
|---|---|
| SO | Linux x86-64 soportado por Informix 12.10 (RHEL/CentOS/Rocky/Alma, SLES, Ubuntu/Debian con compatibilidad) |
| Privilegios | `root` (o `sudo`) |
| RAM / disco | ≥ 2 GB RAM; espacio = suma de los tamaños `*_SIZE_MB` + ~1 GB para `INFORMIXDIR` (el preflight lo calcula) |
| Medios | Servidor Informix 12.10 (.tar/.tgz/.zip) y, si su contrato lo requiere, paquete de licencia |
| Red | Puerto `PORT` (9088 por defecto) libre; salida a repositorios del SO solo si `SKIP_PACKAGES=no` |
| Librerías | libaio, ncurses/tinfo (compat 5), JVM para el edition installer. El toolkit las instala o enlaza; en hosts aislados use `SKIP_PACKAGES=yes` |

## 2. Preparar medios y configuración

```bash
sudo mkdir -p /opt/ifx_media && sudo cp iif.12.10.*.tar INFM_LIC_*.zip /opt/ifx_media/
cp config/toolkit.conf.example config/toolkit.conf
chmod 600 config/toolkit.conf
```

Decida el **rol** (`ROLE=source|target|both`). En producción use un servidor por rol; `both` es para laboratorio.

## 3. Simulacro

```bash
sudo ./scripts/install_informix_1210.sh --plan
```

Muestra configuración efectiva, medios detectados y fases; no modifica nada. Código de salida 0.

## 4. Instalación

```bash
sudo ./scripts/install_informix_1210.sh --yes
```

| Fase | Contenido |
|---|---|
| 1 | Preflight (SO, RAM, disco, puerto, medios) |
| 2 | Paquetes y enlaces de compatibilidad |
| 3 | Límites y `kernel.shmmax` (`TUNE_OS`) |
| 4 | Usuario/grupo del motor |
| 5 | `ids_install -i silent` con response file generado |
| 6 | Licencia/edición (`apply_license.sh --no-restart`) |
| 7 | `~/.informix_env`, `/etc/profile.d/informix.sh`, `sqlhosts`, `/etc/hosts` |
| 8 | Chunks (660), `onconfig`, `alarmprogram.sh` |
| 9 | `oninit -ivy` (primera vez) u `oninit -y` (reinicio); marca `.toolkit_initialized` |
| 10 | `configure_cdc.sh`: espacios, `syscdcv1`, usuario, bases, full-row logging |
| 11 | Servicio systemd, firewall |
| 12 | `verify_cdc_readiness.sh` |

Códigos de salida: `0` correcto · `1` error · `3` instalado pero la verificación reportó fallos.
La bitácora queda en `/var/log/informix-toolkit/` (modo 600, sin contraseñas ni colores ANSI).

## 5. Después

```bash
sudo ./scripts/verify_cdc_readiness.sh --strict
sudo ./scripts/iidr_connection_info.sh --test
```

Las credenciales generadas están en `CREDENTIALS_FILE` (solo root).

## 6. Re-ejecución y reinicio

Repetir el instalador es seguro: omite lo ya hecho. Si el motor estaba apagado, lo arranca **sin** reinicializar.
`--force-reinit` ejecuta `oninit -ivy` y **destruye los datos**: exige `--yes` explícito.

## 7. Desinstalación

```bash
sudo ./scripts/uninstall_informix.sh                 # solo detiene el motor y quita el servicio
sudo ./scripts/uninstall_informix.sh --all --yes     # + INFORMIXDIR, datos, usuarios, credenciales
```
