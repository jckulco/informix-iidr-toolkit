# Informix IIDR Toolkit

Instalación **automática** de IBM Informix 12.10 en Linux, aplicación de su **licencia/edición** y
configuración completa para que la instancia sirva como **source y/o target** de
**IBM InfoSphere Data Replication (IIDR) 11.4** con el motor *CDC for Informix*.

> Aviso: el toolkit no incluye instaladores ni licencias de IBM. Usted aporta los medios que le
> corresponden (ver [`media/README.md`](media/README.md) y [`docs/LICENCIAMIENTO.md`](docs/LICENCIAMIENTO.md)).

## Qué hace

1. Valida el host (SO, RAM, disco, puerto) y prepara dependencias y límites del sistema.
2. Crea usuario/grupo `informix` y ejecuta la instalación silenciosa del servidor.
3. Detecta y aplica el paquete de licencia/edición; verifica la edición resultante.
4. Escribe `onconfig`, `sqlhosts`, entorno, chunks con permisos correctos e inicializa el motor.
5. Crea dbspace de datos, temporal y **sbspace**, la base **`syscdcv1`** (API CDC), el usuario IIDR
   (DBSA + DBA), y las bases **source** / **target** con logging.
6. Activa *full-row logging* en las tablas de demostración, genera servicio systemd y abre el firewall (opcional).
7. Ejecuta una **verificación de preparación para IIDR** (PASS/WARN/FAIL).

Todo es idempotente: puede repetirse sin dañar datos.

## Inicio rápido

```bash
# 1. Coloque los medios en /opt/ifx_media (o defina MEDIA_DIR)
cp config/toolkit.conf.example config/toolkit.conf && chmod 600 config/toolkit.conf
$EDITOR config/toolkit.conf                      # ROLE=source | target | both, puertos, tamaños...

sudo ./scripts/install_informix_1210.sh --plan   # simulacro: no cambia nada
sudo ./scripts/install_informix_1210.sh --yes    # instalación completa

sudo ./scripts/iidr_connection_info.sh --test    # valores para dmconfigurets / Management Console
sudo ./scripts/demo_workload.sh                  # carga de prueba para ver replicar
```

## Scripts

| Script | Función |
|---|---|
| `scripts/install_informix_1210.sh` | Orquestador de 12 fases (`--plan`, `--yes`, `--config`, `--role`, `--force-reinit`) |
| `scripts/apply_license.sh` | Aplica/reaplica la licencia (`--media --mode --force --no-restart`) |
| `scripts/configure_cdc.sh` | Espacios, `syscdcv1`, usuario IIDR, bases, full-row logging (`--fullrowlogging on\|off BD:PROP.TABLA`) |
| `scripts/verify_cdc_readiness.sh` | Verificación PASS/WARN/FAIL (`--role`, `--strict`); salida 0/1/2 |
| `scripts/iidr_connection_info.sh` | Datos de conexión y URL JDBC (`--test --env --host --show-password`) |
| `scripts/iidr_chcclp_demo.sh` | Suscripción de prueba source→target en IIDR solo con CHCCLP (`user`, `setup`, `refresh`, `start`, `status`, `all`) |
| `scripts/demo_workload.sh` | Carga inicial, inserts/updates/deletes, `trickle`, `counts`, menú |
| `scripts/uninstall_informix.sh` | Desinstalación gradual (`--remove-install --purge-data --remove-user --all`) |
| `scripts/lib/common.sh` | Biblioteca común (configuración, validación, utilidades Informix) |

## Pruebas

```bash
sudo bash tests/run_tests.sh      # sintaxis + shellcheck + unitarias + integración + CHCCLP simulado
```

Las pruebas de integración usan un **Informix simulado** (`tests/fakeifx`) porque los medios de IBM no
son redistribuibles. Validan la lógica del toolkit (orden de fases, permisos, idempotencia, secretos,
errores), **no** el comportamiento del motor real. Ver "Limitaciones" en
[`docs/ARQUITECTURA.md`](docs/ARQUITECTURA.md).

## Documentación

- [`docs/INSTALACION.md`](docs/INSTALACION.md) — requisitos y paso a paso
- [`docs/CONFIGURACION.md`](docs/CONFIGURACION.md) — todas las variables
- [`docs/LICENCIAMIENTO.md`](docs/LICENCIAMIENTO.md) — cómo se maneja la licencia
- [`docs/IIDR-SOURCE-TARGET.md`](docs/IIDR-SOURCE-TARGET.md) — qué debe existir y cómo crear instancias/suscripciones
- [`docs/DEMO-IIDR.md`](docs/DEMO-IIDR.md) — laboratorio extremo a extremo
- [`docs/ARQUITECTURA.md`](docs/ARQUITECTURA.md) — diseño, decisiones, límites
- [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) — errores frecuentes
- [`docs/ANALISIS-REPOS-ORIGEN.md`](docs/ANALISIS-REPOS-ORIGEN.md) — análisis de los dos repos que inspiraron el proyecto
- [`CHANGELOG.md`](CHANGELOG.md) · [`CONTRIBUTING.md`](CONTRIBUTING.md) · [`SECURITY.md`](SECURITY.md)

## Licencia

MIT (código del toolkit). El software de IBM se rige por su propio contrato.
