# Changelog

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/); versionado semántico.

## [1.0.8] — 2026-12-02

### Corregido
- `check_ifx_prereqs.sh`: los valores del onconfig con espacios al final (SBSPACENAME, DBSPACETEMP...) daban un FAIL/WARN falso
  ("el espacio no existe"). Detectado en la primera corrida en un servidor real. Nueva prueba con valores rellenados.

## [1.0.7] — 2026-12-02

### Añadido
- `scripts/check_ifx_prereqs.sh`: verificador **autónomo y de solo lectura** para un servidor con Informix 12.10 ya instalado (p. ej. 12.10.FC14X2).
  Un solo archivo (no depende del toolkit). Autodetecta INFORMIXDIR/servidor/onconfig/usuario (proceso `oninit`, perfil global o flags),
  evalúa por separado **source** y **target** (`--role`), muestra cómo corregir cada FAIL y emite veredicto APTO / APTO CON ADVERTENCIAS / NO APTO.
  Códigos de salida 0/1/2/64. Sin `ss`/`netstat` lee `/proc/net/tcp`. Cubierto por 35 pruebas nuevas de integración (casos sanos y negativos).

## [1.0.6] — 2026-12-02

### Corregido
- `iidr_chcclp_demo.sh`: con el Access Server instalado por un usuario distinto de root, `su` interpretaba el `-f` de `chcclp` como opción propia
  (`--fast`) y CHCCLP mostraba su ayuda sin ejecutar nada. El comando ahora se pasa a `su -c` como una sola cadena escapada. Nueva prueba con propietario no root.

## [1.0.5] — 2026-12-02

### Corregido
- `iidr_chcclp_demo.sh`: ejecutado con `sudo` desde un directorio inaccesible para el propietario del Access Server, CHCCLP mostraba su ayuda de
  uso y el error quedaba oculto. Ahora se ejecuta desde `AccessServer/bin` y ese caso se reporta como error; `status` ya no oculta fallos.
- `verify_cdc_readiness.sh` avisaba de tablas sin PRIMARY KEY (`ts_auth`, `ts_confaud`...) tras configurar IIDR: son tablas de metadatos
  que `dmconfigurets` crea en cada base; ahora se excluyen (prefijo `ts_`).

## [1.0.4] — 2026-12-02

### Añadido
- `scripts/iidr_chcclp_demo.sh`: crea y opera una suscripción source→target con CHCCLP (sin Management Console ni Windows). Idempotente.
- Prueba `tests/test_chcclp.sh` con un CHCCLP simulado (`tests/fakeiidr`).
- `docs/IIDR-SOURCE-TARGET.md` reescrito con el flujo validado en RHEL 9.9 + Informix 12.10.FC16 + IIDR 11.4.0.5
  (instalación del engine y del Access Server, `dmconfigurets`, política de contraseñas, comandos CHCCLP verificados).

## [1.0.3] — 2026-12-02

### Corregido
- Un `ontape` nivel 0 exitoso (que imprime "Program over.") se reportaba como fallo tras el reintento con modo 770. Ahora solo "Archive failed" cuenta como error.

## [1.0.2] — 2026-12-02

### Corregido
- Con `umask 077` en root (servidores endurecidos) el directorio del envoltorio de servicio quedaba en modo 700 y systemd fallaba con `203/EXEC Permission denied`. Ahora el toolkit fija `umask 022` y `chmod 755` explícito; los secretos conservan `chmod 600`.

## [1.0.1] — 2026-12-02

Correcciones tras la primera prueba en RHEL 9.9 con Informix 12.10.FC16 Enterprise (medio real).

### Corregido
- Conteos: `dbaccess` real devolvía valores como `0.0`; la carga semilla se omitía y la verificación de `syscdcv1` fallaba. Nuevo `ifx_count`/`int_norm`.
- `ontape` nivel 0: en 12.10 exige modo 770 en el directorio de archive (14.10 exige 700). Se prueba y se reintenta según el mensaje.
- `kernel.shmmax`: en RHEL 9 el valor por defecto (~2^64) desbordaba la aritmética de bash y se *reducía* a 4 GiB. Ahora solo se eleva si es menor.
- Edición sin sufijo (habitual en Enterprise) ya no genera advertencia en la verificación.

## [1.0.0] — 2026-12-02

### Añadido
- Instalador automático de Informix 12.10 en 12 fases, idempotente, con `--plan`.
- Detección y aplicación de licencia/edición con verificación por sufijo de versión.
- Configuración para IIDR 11.4 como source, target o ambos (`syscdcv1`, sbspace, usuario DBSA/DBA, full-row logging).
- `verify_cdc_readiness.sh`, `iidr_connection_info.sh`, `demo_workload.sh`, `uninstall_informix.sh`.
- Simulador de Informix y 204 pruebas automatizadas (68 unitarias, 136 de integración).
- Documentación completa en español.

### Limitaciones conocidas
- No validado contra medios reales de IBM ni contra IIDR real (ver `docs/ARQUITECTURA.md`).
