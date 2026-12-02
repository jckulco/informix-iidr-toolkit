#!/usr/bin/env bash
# =============================================================================
# configure_cdc.sh
#
# Deja una instancia Informix 12.10 en línea lista para IIDR (CDC Replication
# Engine for Informix 11.4) como SOURCE, TARGET o ambos. Es idempotente y puede
# ejecutarse solo, sobre una instalación de Informix que NO haya creado este
# toolkit (ajuste DATA_DIR/INFORMIXDIR/IFX_USER en la configuración).
#
# Qué hace:
#   1. Dbspace de datos, dbspace temporal y sbspace (SBSPACENAME) si faltan.
#   2. Archive nivel 0 (obligatorio tras crear espacios y para el respaldo de logs).
#   3. Base syscdcv1 (API Change Data Capture) con $INFORMIXDIR/etc/syscdcv1.sql.
#   4. Usuario del SO para IIDR (si CDC_USER != IFX_USER) y sus privilegios.
#   5. Bases con logging: SRC_DB (rol source/both) y TGT_DB (rol target/both).
#   6. Esquema de demostración (clientes, pedidos) y datos semilla en el source.
#   7. Full-row logging en las tablas del source (cdc_set_fullrowlogging).
#
# Uso:
#   sudo ./scripts/configure_cdc.sh [--role source|target|both] [--skip-demo]
#   sudo ./scripts/configure_cdc.sh --fullrowlogging on|off BD:PROPIETARIO.TABLA [...]
#
# Opciones:
#   --config ARCHIVO     Archivo de configuración (defecto: config/toolkit.conf)
#   --role R             source | target | both
#   --skip-demo          No crear tablas de demostración
#   --fullrowlogging M   Activa/desactiva full-row logging en las tablas indicadas y sale
#   -y, --yes            No pedir confirmaciones
#   -h, --help           Esta ayuda
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

SBSPACE_NAME="sbspace1"
TEMPDBS_NAME="tempdbs1"
DEMO_TABLES=(clientes pedidos)

CLI_ROLE=""; CLI_SKIP_DEMO=no; CLI_YES=""; FRL_MODE=""; FRL_TABLES=()
while (( $# )); do
  case "$1" in
    --config)  [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --role)    [[ $# -ge 2 ]] || die "--role requiere un valor"; CLI_ROLE="$2"; shift 2 ;;
    --skip-demo) CLI_SKIP_DEMO=yes; shift ;;
    --fullrowlogging)
      [[ $# -ge 2 ]] || die "--fullrowlogging requiere on|off"
      FRL_MODE="$2"; shift 2
      while (( $# )) && [[ "$1" != --* ]]; do FRL_TABLES+=("$1"); shift; done ;;
    -y|--yes)  CLI_YES=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_ROLE" ]] || ROLE="$CLI_ROLE"
[[ "$CLI_SKIP_DEMO" == "no" ]] || CREATE_DEMO_SCHEMA=no
[[ -z "$CLI_YES" ]] || ASSUME_YES=yes
validate_config
export_config
require_root
[[ -n "${TK_CHILD:-}" ]] || { setup_logging configure_cdc; enable_err_trap; }

[[ -x "$INFORMIXDIR/bin/oninit" ]] || die "Informix no está instalado en $INFORMIXDIR (ejecute install_informix_1210.sh)."
is_online || die "El motor Informix no está On-Line. Inícielo (systemctl start informix) y reintente."

# -----------------------------------------------------------------------------
# Full-row logging (modo independiente)
# -----------------------------------------------------------------------------
# set_fullrowlogging 0|1 BD:PROPIETARIO.TABLA
set_fullrowlogging() {
  local flag="$1" tbl="$2"
  [[ "$tbl" =~ ^[a-z][a-z0-9_]*:[A-Za-z0-9_]+\.[a-z][a-z0-9_]*$ ]] || die "Tabla inválida '$tbl' (formato BD:PROPIETARIO.TABLA, todo en minúsculas salvo el propietario)."
  info "cdc_set_fullrowlogging('$tbl', $flag)"
  printf "EXECUTE FUNCTION cdc_set_fullrowlogging('%s', %s);\n" "$tbl" "$flag" | ifx_sql syscdcv1 >/dev/null
}

if [[ -n "$FRL_MODE" ]]; then
  case "$FRL_MODE" in on) flag=1 ;; off) flag=0 ;; *) die "--fullrowlogging admite on|off." ;; esac
  (( ${#FRL_TABLES[@]} > 0 )) || die "Indique al menos una tabla: BD:PROPIETARIO.TABLA"
  db_exists syscdcv1 || die "La base syscdcv1 no existe; ejecute este script sin --fullrowlogging primero."
  for t in "${FRL_TABLES[@]}"; do set_fullrowlogging "$flag" "$t"; done
  ok "Full-row logging $FRL_MODE aplicado a ${#FRL_TABLES[@]} tabla(s)."
  [[ "$flag" == "0" ]] && info "Recuerde reactivarlo (on) antes de reanudar la replicación de esas tablas."
  exit 0
fi

# -----------------------------------------------------------------------------
# 1-2. Almacenamiento y archive nivel 0
# -----------------------------------------------------------------------------
ensure_space() {  # ensure_space TIPO NOMBRE MB   (TIPO: dbspace | temp | sbspace)
  local kind="$1" name="$2" mb="$3" path="$DATA_DIR/${2}.000" flag
  if has_space "$name"; then ok "Espacio '$name' ya existe."; return 1; fi
  case "$kind" in
    dbspace) flag="-c -d $name" ;;
    temp)    flag="-c -d $name -t" ;;
    sbspace) flag="-c -S $name" ;;
  esac
  make_chunk "$path"
  info "Creando $kind '$name' (${mb} MB) en $path"
  as_ifx "onspaces $flag -p '$path' -o 0 -s $(( mb * 1024 ))" || die "onspaces falló al crear '$name'."
  ok "Espacio '$name' creado."
  return 0
}

# run_level0_archive — ontape exige un modo concreto en el directorio de archive y varía entre versiones:
#   12.10: "Directory must have RWX permission for owner/group informix"  -> 770
#   14.10: "Bad READ/WRITE permissions"                                   -> 700
# Se prueba el modo actual y, según el mensaje, se alterna una vez.
run_level0_archive() {
  local out rc=0 dir="$DATA_DIR/backup" mode
  out="$(as_ifx 'ontape -s -L 0 -d' </dev/null 2>&1)" || rc=$?
  printf '%s\n' "$out"
  (( rc == 0 )) && ! grep -qiE 'archive failed|Program over' <<<"$out" && return 0
  if grep -qi 'RWX permission' <<<"$out"; then mode=770
  elif grep -qiE 'Bad READ/WRITE|permission' <<<"$out"; then mode=700
  else return 1; fi
  info "ontape rechazó los permisos de $dir; reintentando con modo $mode..."
  chown "$IFX_USER:$IFX_GROUP" "$dir"; chmod "$mode" "$dir"
  out="$(as_ifx 'ontape -s -L 0 -d' </dev/null 2>&1)" && ! grep -qiE 'archive failed|Program over' <<<"$out" || { printf '%s\n' "$out"; return 1; }
  printf '%s\n' "$out"; ok "Archive nivel 0 completado (directorio de archive con modo $mode)."
}

ensure_storage() {
  header "Almacenamiento (dbspaces / sbspace)"
  local created=0
  prepare_data_dir
  ensure_space dbspace "$DB_DBSPACE"  "$DATA_SIZE_MB"    && created=1 || true
  ensure_space temp    "$TEMPDBS_NAME" "$TEMP_SIZE_MB"   && created=1 || true
  ensure_space sbspace "$SBSPACE_NAME" "$SBSPACE_SIZE_MB" && created=1 || true

  # IIDR/CDC requiere un sbspace por defecto; el temporal se usa para tablas temporales
  as_ifx "onmode -wf SBSPACENAME=$SBSPACE_NAME" >/dev/null || die "No se pudo fijar SBSPACENAME."
  as_ifx "onmode -wf DBSPACETEMP=$TEMPDBS_NAME" >/dev/null \
    || warn "No se pudo fijar DBSPACETEMP en caliente; agréguelo al onconfig y reinicie."
  ok "SBSPACENAME=$SBSPACE_NAME, DBSPACETEMP=$TEMPDBS_NAME"

  # Archive nivel 0: obligatorio tras crear espacios; también habilita el respaldo de logical logs
  if (( created == 1 )) || ! compgen -G "$DATA_DIR/backup/*_L0" >/dev/null; then
    info "Ejecutando archive nivel 0 (ontape)..."
    run_level0_archive || warn "ontape nivel 0 falló. Ejecútelo manualmente: su - $IFX_USER -c 'ontape -s -L 0 -d'"
  else
    ok "Ya existe un archive nivel 0 en $DATA_DIR/backup."
  fi
}

# -----------------------------------------------------------------------------
# 3. syscdcv1
# -----------------------------------------------------------------------------
ensure_syscdcv1() {
  header "Base syscdcv1 (Change Data Capture API)"
  if db_exists syscdcv1; then ok "syscdcv1 ya existe."; return 0; fi
  [[ -f "$INFORMIXDIR/etc/syscdcv1.sql" ]] || die "No existe $INFORMIXDIR/etc/syscdcv1.sql (¿instalación incompleta o edición sin CDC?)."
  info "Ejecutando $INFORMIXDIR/etc/syscdcv1.sql como $IFX_USER..."
  local out rc=0
  out="$(as_ifx 'dbaccess - "$INFORMIXDIR/etc/syscdcv1.sql"' 2>&1)" || rc=$?
  if (( rc != 0 )) || ! db_exists syscdcv1; then
    printf '%s\n' "$out" | sed 's/^/    | /'
    die "No se pudo crear syscdcv1. Causas típicas: sbspace por defecto ausente, permisos, o edición/licencia sin soporte de CDC (ver docs/LICENCIAMIENTO.md)."
  fi
  ok "syscdcv1 creada."
}

# -----------------------------------------------------------------------------
# 4. Usuario IIDR
# -----------------------------------------------------------------------------
ensure_cdc_user() {
  header "Usuario para IIDR: $CDC_USER"
  if [[ "$CDC_USER" == "$IFX_USER" ]]; then
    ok "IIDR usará el usuario del motor '$IFX_USER' (miembro natural de DBSA)."
    return 0
  fi
  resolve_cdc_credentials
  # El grupo primario del motor convierte al usuario en DBSA, requisito de las funciones de control CDC
  ensure_os_user "$CDC_USER" "$CDC_PASS" "$IFX_GROUP"
  ok "Usuario '$CDC_USER' (grupo '$IFX_GROUP' = DBSA). Credenciales en $CREDENTIALS_FILE."
}

grant_cdc_user() {  # grant_cdc_user BASE
  [[ "$CDC_USER" != "$IFX_USER" ]] || return 0
  printf 'GRANT DBA TO %s;\n' "$CDC_USER" | ifx_sql_try "$1" >/dev/null || true
}

# -----------------------------------------------------------------------------
# 5-6. Bases de datos y esquema
# -----------------------------------------------------------------------------
ensure_database() {  # ensure_database NOMBRE
  local db="$1" rc=0
  db_exists "$db" || rc=$?
  if (( rc == 0 )); then ok "La base '$db' ya existe."
  elif (( rc == 1 )); then
    info "Creando base '$db' en $DB_DBSPACE WITH LOG (locale: $DB_LOCALE)..."
    printf 'CREATE DATABASE %s IN %s WITH LOG;\n' "$db" "$DB_DBSPACE" | ifx_sql - >/dev/null \
      || die "No se pudo crear la base '$db'."
    ok "Base '$db' creada con logging."
  else
    die "No se pudo consultar sysmaster:sysdatabases."
  fi
  grant_cdc_user "$db"
}

apply_schema() {  # apply_schema BASE
  info "Aplicando esquema de demostración en '$1'..."
  ifx_sql "$1" < "$TOOLKIT_ROOT/sql/01_demo_schema.sql" >/dev/null || die "Falló el esquema de demostración en '$1'."
  ok "Tablas clientes y pedidos listas en '$1'."
}

seed_source() {
  local n
  n="$(ifx_count "$SRC_DB" "SELECT COUNT(*) FROM clientes")" || die "No se pudo contar las filas de clientes en '$SRC_DB'."
  if [[ "${n:-0}" == "0" ]]; then
    ifx_sql "$SRC_DB" < "$TOOLKIT_ROOT/sql/02_demo_seed.sql" >/dev/null || die "Falló la carga semilla."
    ok "Datos semilla cargados en '$SRC_DB'."
  else
    ok "La tabla clientes de '$SRC_DB' ya tiene datos ($n filas); no se siembra."
  fi
}

ensure_databases() {
  header "Bases de datos (rol: $ROLE)"
  if role_has_source; then
    ensure_database "$SRC_DB"
    if [[ "$CREATE_DEMO_SCHEMA" == "yes" ]]; then apply_schema "$SRC_DB"; seed_source; fi
  fi
  if role_has_target; then
    ensure_database "$TGT_DB"
    if [[ "$CREATE_DEMO_SCHEMA" == "yes" ]]; then apply_schema "$TGT_DB"; fi
  fi
  grant_cdc_user syscdcv1
}

# -----------------------------------------------------------------------------
# 7. Full-row logging en el source
# -----------------------------------------------------------------------------
ensure_fullrowlogging() {
  role_has_source || return 0
  [[ "$ENABLE_FULLROWLOGGING" == "yes" ]] || { info "ENABLE_FULLROWLOGGING=no: se omite."; return 0; }
  [[ "$CREATE_DEMO_SCHEMA" == "yes" ]] || { info "Sin esquema de demostración: active full-row logging en sus tablas con --fullrowlogging on."; return 0; }
  header "Full-row logging en tablas del source"
  local t
  for t in "${DEMO_TABLES[@]}"; do set_fullrowlogging 1 "${SRC_DB}:${IFX_USER}.${t}"; done
  ok "Full-row logging activo en: ${DEMO_TABLES[*]}"
  warn "Con full-row logging activo, un ALTER TABLE sobre esas tablas falla: desactívelo (--fullrowlogging off), haga el DDL y reactívelo."
}

# -----------------------------------------------------------------------------
header "Configuración CDC — rol: $ROLE"
ensure_storage
ensure_syscdcv1
ensure_cdc_user
ensure_databases
ensure_fullrowlogging
ok "Configuración CDC completada."
