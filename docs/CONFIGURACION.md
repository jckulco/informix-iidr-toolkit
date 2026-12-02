# Referencia de configuración

Precedencia: **variable de entorno > `config/toolkit.conf` > default**. Se valida todo antes de actuar
(identificadores `^[a-z][a-z0-9_]*$`, rutas absolutas sin metacaracteres, puertos 1–65535, etc.).
El archivo se carga con `source`: **entrecomille valores con `;` o espacios**.
`--config RUTA` o `TOOLKIT_CONF=RUTA` seleccionan otro archivo.

| Variable | Default | Descripción |
|---|---|---|
| `MEDIA_DIR` | `/opt/ifx_media` | Carpeta de medios |
| `IDS_MEDIA` / `LIC_MEDIA` | vacío | Rutas explícitas si hay ambigüedad |
| `STAGE_DIR` | `/opt/informix_stage` | Área temporal (se elimina; `KEEP_STAGE=yes` la conserva) |
| `LICENSE_MODE` | `auto` | `required` · `auto` · `skip` |
| `EXPECTED_EDITION` | vacío | Sufijo esperado (DE, IE, WE, EE, AEE, E) |
| `FORCE_LICENSE` | `no` | Reaplicar aunque ya conste |
| `SKIP_PREREQ_CHECK` / `SKIP_PACKAGES` | `no` | Omitir validaciones / instalación de paquetes |
| `INFORMIXDIR` | `/opt/informix` | Destino de la instalación |
| `IFX_USER` `IFX_GROUP` `IFX_UID` `IFX_GID` `IFX_HOME` | `informix` … | Cuenta del motor |
| `IFX_PASS` | aleatoria | Se guarda en `CREDENTIALS_FILE` |
| `CREDENTIALS_FILE` | `/root/.informix-toolkit/credentials` | Modo 600 |
| `SERVERNAME` / `SERVERNUM` | `ifxcdc` / `1` | `DBSERVERNAME` y `SERVERNUM` |
| `PORT` / `LISTEN_ADDR` | `9088` / `auto` | `sqlhosts` (protocolo `onsoctcp`) |
| `DB_LOCALE` / `CLIENT_LOCALE` | `en_US.utf8` | Locales |
| `DATA_DIR` | `/data/informix` | Chunks y directorio de archive (700) |
| `ROOT_SIZE_MB` `DATA_SIZE_MB` `SBSPACE_SIZE_MB` `TEMP_SIZE_MB` | 1536 / 2048 / 1024 / 512 | Tamaños de chunk |
| `LOGFILES` `LOGSIZE_MB` `PHYSFILE_MB` | 8 / 50 / 200 | Registros lógicos y físico |
| `EXTRA_ONCONFIG` | vacío | `'CLAVE=valor;CLAVE2=valor'` |
| `DB_DBSPACE` | `datadbs1` | Dbspace de las bases |
| `TUNE_OS` | `yes` | Límites y shmmax |
| `OPEN_FIREWALL` | `auto` | `auto` · `yes` · `no` |
| `ROLE` | `both` | `source` · `target` · `both` |
| `SRC_DB` / `TGT_DB` | `cdcsrc` / `cdctgt` | Nombres de BD |
| `CDC_USER` / `CDC_PASS` | = `IFX_USER` / aleatoria | Usuario que usará IIDR |
| `CREATE_DEMO_SCHEMA` | `yes` | Tablas `clientes`, `pedidos` (+ semilla en source) |
| `ENABLE_FULLROWLOGGING` | `yes` | `cdc_set_fullrowlogging` en tablas demo |
| `ASSUME_YES` / `FORCE_REINIT` | `no` | No preguntar / `oninit -ivy` (destructivo) |

## Configuración que el toolkit aplica en `onconfig`

`ROOTPATH/ROOTSIZE`, `DBSERVERNAME`, `SERVERNUM`, `LOGFILES/LOGSIZE`, `PHYSFILE`, `DYNAMIC_LOGS 2`,
`ALARMPROGRAM` (con `BACKUPLOGS=Y`), `TAPEDEV`=`DATA_DIR/backup` y `LTAPEDEV`=`DATA_DIR/logbackup`, y por `onmode -wf`:
`SBSPACENAME` y `DBSPACETEMP`. Después `EXTRA_ONCONFIG`.
