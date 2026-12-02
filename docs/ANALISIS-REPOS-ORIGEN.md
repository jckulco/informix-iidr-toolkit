# Análisis de los repositorios de origen

Este proyecto se diseñó tras revisar dos repositorios. Este documento resume qué hace cada uno, cómo se
comparan y qué se adoptó, corrigió o descartó. El código del toolkit es nuevo; no copia texto ni autoría de ellos.

## 1. `Informix-12.10-Express-Edition-Toolkit` (3 scripts, ~900 líneas)

| Archivo | Función |
|---|---|
| `install_informix.sh` | Instalación de Informix 12.10 **Express** en RHEL 8/9: dependencias, usuario, `ids_install` silencioso, `onconfig`, `sqlhosts`, `/etc/hosts`, `hosts.equiv`, rootdbs, inicialización, autenticación remota, servicio systemd |
| `setup_cdc_audit.sh` | "CDC" mediante **triggers de auditoría** que copian cambios a tablas de bitácora |
| `load_test_data.sh` | Datos de prueba en tablas relacionales |

Fortalezas: cubre 12.10 explícitamente, detecta IP del host y del bridge Docker (multi-red), crea servicio systemd,
estructura clara por secciones.

Limitaciones observadas:

* Medio fijo en una ruta y un nombre de archivo exactos; sin parámetros ni archivo de configuración.
* Sin gestión de licencia (Express no la requiere, pero no sirve para otras ediciones).
* La "CDC" por triggers **no es la API CDC de Informix**: no usa `syscdcv1`, sbspace ni `cdc_set_fullrowlogging`,
  por lo que **IIDR no puede usarla**. Además añade carga transaccional y no captura DDL.
* Autenticación remota apoyada en `hosts.equiv` (confianza por host, poco recomendable).
* Limpia instalaciones previas dentro del flujo normal (riesgo para datos existentes).
* Sin pruebas, sin verificación de estado final ni modo de simulacro.

## 2. `informix-cdc-enterprise-toolkit` (2 scripts, ~750 líneas + documentación)

| Archivo | Función |
|---|---|
| `scripts/install_informix_cdc_source.sh` | Instala Informix **14.10.FC11** como *source* de IIDR/CDC 11.4: desempaqueta medios anidados, `ids_install -i silent`, aplica el *edition installer* (`aee_edition.jar`), permisos, chunks, `onconfig`, `oninit` setuid, `onmode -wf SBSPACENAME/DBSPACETEMP`, `syscdcv1`, bases con logging |
| `scripts/iidr_customers_menu_informix.sh` | Menú para crear tabla, insertar y borrar filas capturables por IIDR |
| `docs/` `CHANGELOG` `CONTRIBUTING` `SECURITY` `LICENSE` | Documentación y gobierno del proyecto |

Fortalezas: conoce los requisitos reales de CDC (`syscdcv1`, sbspace, logging, `oninit` 6755, chunks 660,
`onconfig` ≠ 600, archive 700, `INFORMIXDIR` sin escritura de grupo), maneja licencia por *edition installer*,
documentación completa y orientada a IIDR.

Limitaciones observadas:

* Solo **source**, y solo **14.10**; nombres de medios y valores rígidos.
* Variables de configuración dispersas en el script; sin validación estricta ni archivo `.conf`.
* Sin rol *target*, sin verificador independiente, sin utilidad para entregar datos a `dmconfigurets`/JDBC.
* Sin pruebas automatizadas ni simulacro.

## 3. Comparación

| Aspecto | Express (12.10) | CDC (14.10) | Este toolkit |
|---|---|---|---|
| Versión | 12.10 | 14.10 | **12.10** |
| Compatible con IIDR | No (triggers) | Sí, solo source | **Sí, source, target o ambos** |
| `syscdcv1` / sbspace | No | Sí | **Sí** |
| Full-row logging (`cdc_set_fullrowlogging`) | No | No (no aparece en los scripts) | **Sí, gestionable** |
| Licencia | No | Edition installer fijo | **Detección automática, modos, verificación de edición** |
| Configuración | Variables en el script | Variables en el script | **`.conf` + entorno + defaults, validado** |
| Idempotencia | Parcial (limpia instalación previa) | Marcas parciales | **Marcas por fase; nunca reinicializa sin `--force-reinit --yes`** |
| Secretos | Contraseña fija en el script (`informix123`) | Contraseña por variable, default `informix` | **Aleatorias, archivo 600, bitácora sin secretos** |
| Verificación | Resumen | Resumen | **`verify_cdc_readiness.sh` PASS/WARN/FAIL con códigos de salida** |
| Pruebas | No | No | **68 unitarias + 136 de integración (simulador)** |
| Documentación | README | README + docs | README + 8 documentos |

## 4. Qué se adoptó, mejoró o descartó

Adoptado (conceptos): medios anidados, *edition installer*, requisitos de permisos del motor, `onmode -wf`,
servicio systemd, detección de IP, estructura de documentación y gobierno (CHANGELOG, CONTRIBUTING, SECURITY).

Mejorado: parametrización total, validación estricta, idempotencia, `--plan`, rol source/target, verificador,
información de conexión para IIDR, desinstalación gradual y segura (`safe_rm_tree`), registro con ANSI eliminado.

Descartado:

* Auditoría por **triggers** del repo Express: reemplazada por CDC basado en log, que es lo que IIDR consume.
* `hosts.equiv` y limpieza automática de instalaciones previas.
* Contraseñas fijas o por defecto (`informix123` / `informix`).

## 5. Nota de honestidad

Algunas decisiones se **infieren** de los repos y de documentación pública de IBM y no se pudieron validar con medios
reales (propiedades del response file de 12.10, mecanismo exacto de licencia 12.10, ediciones con API CDC).
Están señaladas en [`LICENCIAMIENTO.md`](LICENCIAMIENTO.md) e [`IIDR-SOURCE-TARGET.md`](IIDR-SOURCE-TARGET.md).
