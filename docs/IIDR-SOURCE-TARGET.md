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

## Pasos en el lado de IIDR (fuera del alcance del toolkit)

1. En el servidor IIDR, cree la instancia del motor con `dmconfigurets` (los puertos 11001/11002 son solo una sugerencia
   habitual), indicando `INFORMIXDIR`, `INFORMIXSERVER`, base `syscdcv1` y el usuario `CDC_USER`.
2. En Management Console cree el *datastore* source (`SRC_DB`) y target (`TGT_DB`) con esas instancias.
3. Cree la suscripción y asigne `clientes` y `pedidos`; elija el método de refresh y mirroring.
4. Genere carga con `demo_workload.sh` y compare con `demo_workload.sh counts`.

## Operación

* **DDL en tablas con full-row logging**: desactive antes (`configure_cdc.sh --fullrowlogging off BD:prop.tabla`), haga el `ALTER`
  y reactive.
* Para tablas propias: `configure_cdc.sh --fullrowlogging on BD:propietario.tabla`. El nombre se valida estrictamente.
* Evite `TRUNCATE` en tablas replicadas salvo que valide su tratamiento en IIDR: el demo usa `DELETE`.

## Por confirmar en su entorno

No se pudo ejecutar contra IIDR real. Confirme con la documentación de IBM de su versión: valores por defecto de
`dmconfigurets`, si IIDR activa full-row logging por sí mismo y qué ediciones de Informix admiten la API CDC.
