# Informix como source y target de IIDR 11.4

## Qué exige IIDR (CDC for Informix) y qué hace el toolkit

| Requisito | Implementación |
|---|---|
| Base **con logging** (`WITH LOG`) | `ensure_database` crea `SRC_DB`/`TGT_DB` con log |
| Base **`syscdcv1`** (API CDC) | `dbaccess -  $INFORMIXDIR/etc/syscdcv1.sql` (`ensure_syscdcv1`) |
| **sbspace** y `SBSPACENAME` | `onspaces -c -S sbspace1` + `onmode -wf SBSPACENAME=sbspace1` |
| Espacio temporal | `tempdbs1` + `DBSPACETEMP` |
| Usuario con privilegios | `CDC_USER`: grupo `informix` (DBSA) + `GRANT DBA` en cada BD y en `syscdcv1` |
| Logs lógicos protegidos | Archive nivel 0 (`ontape`), `DYNAMIC_LOGS 2`, `BACKUPLOGS=Y` |
| *Full-row logging* | `EXECUTE FUNCTION cdc_set_fullrowlogging('bd:propietario.tabla', 1)` en `syscdcv1` |
| Conectividad | `sqlhosts` `onsoctcp`, firewall opcional |
| PK en tablas | `verify_cdc_readiness.sh` avisa de tablas sin PK |

El **rol** (`ROLE`) decide qué bases se crean. Source y target son **bases y motores CDC independientes**;
pueden convivir en un servidor (laboratorio) o estar en servidores distintos (recomendado).

## Datos para el Management Console / `dmconfigurets`

```bash
sudo ./scripts/iidr_connection_info.sh            # muestra servidor, puerto, BD, usuario y URL JDBC
sudo ./scripts/iidr_connection_info.sh --env      # variables listas para exportar
sudo ./scripts/iidr_connection_info.sh --show-password
```

URL JDBC: `jdbc:informix-sqli://HOST:PORT/BASE:INFORMIXSERVER=SERVIDOR`.

## Pasos en el lado de IIDR

Validado de punta a punta en RHEL 9.9 con Informix 12.10.FC16 e IIDR 11.4.0.5 (Replication Engine for Informix + Access Server
en el mismo servidor). Todo por línea de comandos: no hace falta Windows ni Management Console.

### 1. Instalar el Replication Engine for Informix

El instalador (`setup-iidr-11.4.0.5-*-linux-x86.bin`) extrae ~2.4 GB en `/tmp`; si no hay espacio, apúntelo a otro disco:

```bash
sudo mkdir -p /opt/iidr_tmp && sudo chown $USER: /opt/iidr_tmp   # el directorio debe existir
export IATEMPDIR=/opt/iidr_tmp TMPDIR=/opt/iidr_tmp
./setup-iidr-11.4.0.5-*-linux-x86.bin
```

En el asistente: *Install new product* → datastore **IBM Informix Dynamic Server** → offering según su licencia.
Al terminar responda **No** a "Launch Configuration Tool" y ábralo a mano con el entorno de Informix:

```bash
. /etc/profile.d/informix.sh
/opt/IBM/InfoSphereDataReplication/ReplicationEngineforIBMInformixDynamicServer/bin/dmconfigurets
```

### 2. Crear las instancias (`dmconfigurets`)

Una instancia por base. Valores (de `iidr_connection_info.sh`); las preguntas que no figuran se dejan por defecto:

| Pregunta | Source | Target |
|---|---|---|
| Nombre / puerto de la instancia | `ifx_source` / `11001` | `ifx_target` / `11002` |
| JMS o TCP/IP (y/n) | `n` (solo TCP) | `n` |
| Nodo único (y/n) | `y` | `y` |
| Informix server | `ifxcdc` | `ifxcdc` |
| Host | IP de `sqlhosts` | igual |
| Base / puerto Informix | `cdcsrc` / `9088` | `cdctgt` / `9088` |
| Parámetros avanzados | `n` | `n` |
| Usuario / contraseña | `informix` / ver credenciales | igual |
| Esquema de metadatos | `informix` | `informix` |

Resultado esperado en *List instances*: ambas en estado `running`.

### 3. Instalar y arrancar el Access Server

Instalador `iidraccess-11.4.0.5-*-linux-x86-setup.bin` (modo consola, valores por defecto: puerto 10101, sin LDAP).

```bash
cd /opt/IBM/InfoSphereDataReplication/AccessServer/bin
nohup ./dmaccessserver > /tmp/accessserver.out 2>&1 &
```

### 4. Usuario, datastores y suscripción (CHCCLP)

```bash
export IIDR_AS_PASS='Clave2026'     # política: mínimo 6 caracteres, 2 letras y 2 no alfabéticos
sudo -E ./scripts/iidr_chcclp_demo.sh user      # crea el usuario del Access Server (rol SYSADMIN)
sudo -E ./scripts/iidr_chcclp_demo.sh all       # setup + refresh + start + status
sudo ./scripts/demo_workload.sh insert-pedidos 10 && sudo ./scripts/demo_workload.sh counts
```

`iidr_chcclp_demo.sh` genera y ejecuta scripts CHCCLP temporales (modo 700, borrados al terminar) y es idempotente:
`setup` solo agrega lo que falta. Los comandos usados (sintaxis verificada en 11.4.0.5) son:

```
add access datastore name D hostname H port P;
add access connection username U datastore D dbuser DBU dbpassword ***;
connect datastore name SRC context source;  connect datastore name TGT context target;
add subscription name S;  select subscription name S;
add table mapping sourceSchema informix sourceTable T targetSchema informix targetTable T;
select table mapping sourceSchema informix sourceTable T;  flag refresh;
start refresh wait 30;  monitor subscription refresh;
start mirroring;  monitor replication;  monitor subscription activity;
```

Notas aprendidas en la práctica:

* `help "comando";` (con comillas dobles) muestra la sintaxis de cada comando; `help;` los lista.
* `start mirroring` es asíncrono: `monitor subscription activity` falla con `ERR2330` hasta que la suscripción pasa a *Mirror Continuous* (unos segundos).
* `dmcreateuser` acepta contraseñas que luego **CHCCLP rechaza** por la política (`ERR2001`): valídelas antes.
* `dbaccess` no admite `USING 'clave'` en scripts; para probar credenciales use la propia conexión de `dmconfigurets`.
* En imágenes con `pam_wheel` activo en `/etc/pam.d/su`, `su - informix` falla para usuarios fuera de `wheel`: no lo use como prueba de contraseña.
* Detener: `end replication;` (aparece en los tutoriales de IBM; no verificado aquí).

## Operación

* **DDL en tablas con full-row logging**: desactive antes (`configure_cdc.sh --fullrowlogging off BD:prop.tabla`), haga el `ALTER`
  y reactive.
* Para tablas propias: `configure_cdc.sh --fullrowlogging on BD:propietario.tabla`. El nombre se valida estrictamente.
* Evite `TRUNCATE` en tablas replicadas salvo que valide su tratamiento en IIDR: el demo usa `DELETE`.

## Por confirmar en su entorno

El flujo anterior se validó con Informix 12.10.FC16 (build sin sufijo de edición) e IIDR 11.4.0.5. Confirme con su contrato
que su edición cubre CDC/IIDR, y con IBM si IIDR activa full-row logging por sí mismo (el toolkit lo activa explícitamente).
