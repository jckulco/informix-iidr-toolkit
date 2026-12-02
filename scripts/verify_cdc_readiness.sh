#!/usr/bin/env bash
# =============================================================================
# verify_cdc_readiness.sh
#
# Informe PASS / WARN / FAIL de la preparación de Informix 12.10 para actuar como
# SOURCE y/o TARGET de IIDR (CDC Replication Engine for Informix 11.4).
# Solo lectura: no modifica nada.
#
# Uso:
#   sudo ./scripts/verify_cdc_readiness.sh [--role source|target|both] [--strict]
#
# Opciones:
#   --config ARCHIVO   Archivo de configuración (defecto: config/toolkit.conf)
#   --role R           Rol a verificar (defecto: el configurado)
#   --strict           Las advertencias (WARN) también producen código de salida 2
#   -h, --help         Esta ayuda
#
# Código de salida: 0 = sin fallos · 1 = hay FAIL · 2 = solo WARN con --strict
# =============================================================================
# shellcheck disable=SC2015  # r_pass/r_warn/r_fail siempre devuelven 0: el patrón A && B || C es intencional
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

CLI_ROLE=""; STRICT=no
while (( $# )); do
  case "$1" in
    --config) [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --role)   [[ $# -ge 2 ]] || die "--role requiere un valor"; CLI_ROLE="$2"; shift 2 ;;
    --strict) STRICT=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_ROLE" ]] || ROLE="$CLI_ROLE"
validate_config
resolve_listen_addr
export_config
require_root
[[ -n "${TK_CHILD:-}" ]] || setup_logging verify

N_PASS=0; N_WARN=0; N_FAIL=0
r_pass() { N_PASS=$((N_PASS + 1)); printf '  %s[PASS]%s %s\n' "$C_GREEN"  "$C_RST" "$*"; }
r_warn() { N_WARN=$((N_WARN + 1)); printf '  %s[WARN]%s %s\n' "$C_YELLOW" "$C_RST" "$*"; }
r_fail() { N_FAIL=$((N_FAIL + 1)); printf '  %s[FAIL]%s %s\n' "$C_RED"    "$C_RST" "$*"; }

CONF_ONCONFIG="$INFORMIXDIR/etc/${ONCONFIG_FILE}"

# -----------------------------------------------------------------------------
check_install() {
  header "Instalación y motor"
  if [[ -x "$INFORMIXDIR/bin/oninit" ]]; then r_pass "Informix instalado en $INFORMIXDIR"
  else r_fail "No existe $INFORMIXDIR/bin/oninit"; return; fi

  local ver suf
  ver="$(ifx_build_version)"; suf="$(edition_suffix "$ver")"
  if [[ -n "$ver" ]]; then
    r_pass "Versión $ver — edición: $(edition_name "$suf")"
    [[ "$ver" == 12.10.* ]] || r_warn "La versión no es 12.10 (el toolkit está diseñado para 12.10)."
  else r_warn "No se pudo determinar la versión con 'onstat -V'."; fi

  local perm own
  perm="$(stat -c '%a' "$INFORMIXDIR/bin/oninit")"; own="$(stat -c '%U:%G' "$INFORMIXDIR/bin/oninit")"
  if [[ "$perm" == "6755" && "$own" == "root:$IFX_GROUP" ]]; then r_pass "oninit setuid root ($own, $perm)"
  else r_fail "oninit con $own modo $perm: debe ser root:$IFX_GROUP 6755 (si no, el motor no autentica clientes remotos)"; fi

  if is_online; then r_pass "Motor On-Line"; else r_fail "El motor NO está On-Line (onstat - != 5)"; fi
}

check_config() {
  header "Configuración (onconfig / red)"
  if [[ -f "$CONF_ONCONFIG" ]]; then r_pass "onconfig: $CONF_ONCONFIG"; else r_fail "No existe $CONF_ONCONFIG"; return; fi

  [[ "$(get_onconfig DBSERVERNAME "$CONF_ONCONFIG")" == "$SERVERNAME" ]] \
    && r_pass "DBSERVERNAME=$SERVERNAME" || r_fail "DBSERVERNAME en onconfig difiere de $SERVERNAME"
  [[ "$(get_onconfig SBSPACENAME "$CONF_ONCONFIG")" == "sbspace1" ]] \
    && r_pass "SBSPACENAME=sbspace1 (requerido por CDC)" || r_fail "SBSPACENAME no está fijado a sbspace1"

  local stat_mode; stat_mode="$(stat -c '%a' "$CONF_ONCONFIG")"
  [[ "$stat_mode" == "660" || "$stat_mode" == "640" || "$stat_mode" == "644" ]] \
    && r_pass "Permisos del onconfig: $stat_mode" || r_warn "Permisos del onconfig $stat_mode (Informix rechaza 600 y o+w)"

  local alarm="$INFORMIXDIR/etc/alarmprogram.sh"
  if [[ -f "$alarm" ]] && grep -qE '^BACKUPLOGS=Y' "$alarm"; then r_pass "Respaldo automático de logical logs activo (BACKUPLOGS=Y)"
  else r_warn "BACKUPLOGS no es Y: los logical logs pueden llenarse y bloquear el motor"; fi

  local dl; dl="$(get_onconfig DYNAMIC_LOGS "$CONF_ONCONFIG")"
  [[ "$dl" == "2" ]] && r_pass "DYNAMIC_LOGS=2" || r_warn "DYNAMIC_LOGS=${dl:-<sin valor>} (se recomienda 2 para cargas grandes de IIDR)"

  # sqlhosts
  local sh="$INFORMIXDIR/etc/sqlhosts"
  if grep -qE "^${SERVERNAME}[[:space:]]+onsoctcp[[:space:]]+${EFFECTIVE_LISTEN_ADDR}[[:space:]]+${PORT}\$" "$sh" 2>/dev/null; then
    r_pass "sqlhosts: $SERVERNAME onsoctcp $EFFECTIVE_LISTEN_ADDR $PORT"
  else r_fail "sqlhosts no contiene la entrada esperada para $SERVERNAME ($EFFECTIVE_LISTEN_ADDR:$PORT)"; fi

  if port_listening "$PORT"; then r_pass "Puerto $PORT en escucha"; else r_fail "Nadie escucha en el puerto $PORT"; fi

  if (exec 3<>"/dev/tcp/${EFFECTIVE_LISTEN_ADDR}/${PORT}") 2>/dev/null; then r_pass "Conexión TCP a ${EFFECTIVE_LISTEN_ADDR}:${PORT}"
  else r_fail "No se pudo abrir conexión TCP a ${EFFECTIVE_LISTEN_ADDR}:${PORT}"; fi

  if [[ ! "$EFFECTIVE_LISTEN_ADDR" == 127.* ]]; then
    if systemctl is-active --quiet firewalld 2>/dev/null; then
      firewall-cmd --query-port="${PORT}/tcp" >/dev/null 2>&1 \
        && r_pass "firewalld permite ${PORT}/tcp" || r_warn "firewalld activo y ${PORT}/tcp no está abierto (clientes remotos no conectarán)"
    fi
  else
    r_warn "Escucha solo en loopback ($EFFECTIVE_LISTEN_ADDR): un motor IIDR en otro host no podrá conectar"
  fi

  local free; free="$(free_mb "$DATA_DIR")"
  (( free >= 500 )) && r_pass "Espacio libre en DATA_DIR: ${free} MB" || r_warn "Poco espacio libre en DATA_DIR: ${free} MB"
}

check_storage() {
  header "Almacenamiento"
  is_online || { r_fail "Sin motor en línea no se puede revisar el almacenamiento"; return; }
  local s
  for s in "$DB_DBSPACE" tempdbs1 sbspace1; do
    has_space "$s" && r_pass "Espacio '$s' presente" || r_fail "Falta el espacio '$s'"
  done
  if compgen -G "$DATA_DIR/backup/*_L0" >/dev/null; then r_pass "Existe archive nivel 0 en $DATA_DIR/backup"
  else r_warn "No hay archive nivel 0 en $DATA_DIR/backup (ejecute: su - $IFX_USER -c 'ontape -s -L 0 -d')"; fi
}

check_cdc_api() {
  header "API de Change Data Capture (syscdcv1)"
  is_online || { r_fail "Sin motor en línea"; return; }
  local rc=0
  db_exists syscdcv1 || rc=$?
  if (( rc == 0 )); then r_pass "Base syscdcv1 existe"
  else r_fail "Base syscdcv1 no existe (ejecute scripts/configure_cdc.sh)"; return; fi

  local n
  n="$(ifx_count syscdcv1 "SELECT COUNT(*) FROM sysprocedures WHERE procname LIKE 'cdc%'" 2>/dev/null || true)"
  if [[ "${n:-0}" =~ ^[0-9]+$ ]] && (( n > 0 )); then r_pass "syscdcv1 expone $n rutinas cdc_*"
  else r_fail "syscdcv1 no contiene rutinas cdc_* (instalación incompleta de la API CDC)"; fi
}

check_database() {  # check_database NOMBRE ROL
  local db="$1" kind="$2" row logging tables
  header "Base de datos $kind: $db"
  local rc=0; db_exists "$db" || rc=$?
  if (( rc != 0 )); then r_fail "La base '$db' no existe"; return; fi
  r_pass "Base '$db' existe"

  row="$(ifx_query sysmaster "SELECT is_logging, is_buff_log, is_ansi FROM sysdatabases WHERE name = '$db'" || true)"
  logging="${row%%|*}"
  if [[ "$logging" == "1" ]]; then
    r_pass "Logging de transacciones activo (is_logging|is_buff_log|is_ansi = $row)"
  else
    r_fail "La base '$db' NO tiene logging (requisito de IIDR). Recréela WITH LOG o use ontape/onbar para activarlo."
  fi

  local utype
  utype="$(ifx_query "$db" "SELECT usertype FROM sysusers WHERE username = '$CDC_USER'" 2>/dev/null || true)"
  if [[ "$utype" == "D" ]]; then r_pass "Usuario '$CDC_USER' tiene DBA en '$db'"
  elif [[ -z "$utype" && "$CDC_USER" == "$IFX_USER" ]]; then r_pass "Usuario '$CDC_USER' es el propietario/DBSA del motor"
  else r_fail "Usuario '$CDC_USER' sin DBA en '$db' (tipo: ${utype:-ninguno}). Ejecute: GRANT DBA TO $CDC_USER;"; fi

  tables="$(ifx_query "$db" "SELECT t.tabname FROM systables t WHERE t.tabid >= 100 AND t.tabtype = 'T' AND t.tabname[1,3] <> 'ts_' AND NOT EXISTS (SELECT 1 FROM sysconstraints c WHERE c.tabid = t.tabid AND c.constrtype = 'P')" 2>/dev/null || true)"
  if [[ -z "$tables" ]]; then r_pass "Todas las tablas de usuario tienen PRIMARY KEY (se excluyen las tablas ts_* de metadatos de IIDR)"
  else r_warn "Tablas sin PRIMARY KEY (IIDR las replica con peor rendimiento/riesgo de duplicados): $(tr '\n' ' ' <<<"$tables")"; fi
}

check_edition_hint() {
  header "Licencia / edición"
  local ver suf
  ver="$(ifx_build_version)"; suf="$(edition_suffix "$ver")"
  case "$suf" in
    DE|IE|WE|EE|AEE|ADE|E)
      r_pass "Sufijo de edición reconocido: $suf ($(edition_name "$suf"))"
      ;;
    "") r_pass "Build sin sufijo de edición ($ver): es lo habitual en Enterprise; confirme que su contrato cubre CDC/IIDR (docs/LICENCIAMIENTO.md)." ;;
    *) r_warn "Sufijo de edición no catalogado '$suf'. Confirme que su licencia cubre CDC/IIDR (docs/LICENCIAMIENTO.md)." ;;
  esac
  if [[ -n "$EXPECTED_EDITION" ]]; then
    [[ "$suf" == "$EXPECTED_EDITION" ]] && r_pass "Coincide con EXPECTED_EDITION=$EXPECTED_EDITION" \
      || r_fail "Edición '$suf' distinta de EXPECTED_EDITION='$EXPECTED_EDITION'"
  fi
}

# -----------------------------------------------------------------------------
header "Verificación de preparación IIDR — rol: $ROLE"
check_install
check_config
check_storage
check_cdc_api
check_edition_hint
if role_has_source; then check_database "$SRC_DB" "SOURCE"; fi
if role_has_target; then check_database "$TGT_DB" "TARGET"; fi

header "Resultado"
printf '  PASS: %s   WARN: %s   FAIL: %s\n' "$N_PASS" "$N_WARN" "$N_FAIL"
if (( N_FAIL > 0 )); then err "Hay $N_FAIL verificación(es) fallida(s)."; exit 1; fi
if (( N_WARN > 0 )); then
  warn "Sin fallos, con $N_WARN advertencia(s)."
  [[ "$STRICT" == "yes" ]] && exit 2
else
  ok "Todo en orden: la instancia está lista para IIDR."
fi
exit 0
