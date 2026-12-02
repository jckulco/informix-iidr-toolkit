#!/usr/bin/env bash
# =============================================================================
# iidr_connection_info.sh
#
# Imprime los valores que necesita para crear las instancias del CDC Replication
# Engine for Informix (dmconfigurets) y los datastores en IIDR Management Console,
# y opcionalmente prueba la conectividad. Solo lectura.
#
# Uso:
#   sudo ./scripts/iidr_connection_info.sh [opciones]
#
# Opciones:
#   --config ARCHIVO   Archivo de configuración (defecto: config/toolkit.conf)
#   --role R           source | target | both (defecto: el configurado)
#   --host HOST        Host/IP con el que los clientes remotos alcanzan este servidor
#                      (defecto: la dirección de escucha de sqlhosts)
#   --show-password    Muestra la contraseña del usuario IIDR (por defecto solo la ruta del archivo)
#   --test             Prueba TCP y acceso SQL a cada base y a syscdcv1
#   --env              Salida KEY=VALUE para automatización (sin contraseña)
#   -h, --help         Esta ayuda
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

CLI_ROLE=""; CLI_HOST=""; SHOW_PASS=no; DO_TEST=no; AS_ENV=no
while (( $# )); do
  case "$1" in
    --config) [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --role)   [[ $# -ge 2 ]] || die "--role requiere un valor"; CLI_ROLE="$2"; shift 2 ;;
    --host)   [[ $# -ge 2 ]] || die "--host requiere un valor"; CLI_HOST="$2"; shift 2 ;;
    --show-password) SHOW_PASS=yes; shift ;;
    --test)   DO_TEST=yes; shift ;;
    --env)    AS_ENV=yes; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_ROLE" ]] || ROLE="$CLI_ROLE"
validate_config
resolve_listen_addr
[[ -z "$CLI_HOST" ]] || valid_addr "$CLI_HOST" || die "--host inválido."
HOST="${CLI_HOST:-$EFFECTIVE_LISTEN_ADDR}"
require_root

if [[ "$CDC_USER" == "$IFX_USER" ]]; then PASS_VAL="$(_cred_get IFX_PASS)"; else PASS_VAL="$(_cred_get CDC_PASS)"; fi
JDBC_JAR="$INFORMIXDIR/jdbc/lib/ifxjdbc.jar"

jdbc_url() { printf 'jdbc:informix-sqli://%s:%s/%s:INFORMIXSERVER=%s' "$HOST" "$PORT" "$1" "$SERVERNAME"; }

print_block() {  # print_block ETIQUETA BASE INSTANCIA PUERTO_CDC
  local label="$1" db="$2" inst="$3" cdcport="$4"
  header "$label — base de datos '$db'"
  printf '  %-34s %s\n' "Nombre de instancia sugerido:"   "$inst"
  printf '  %-34s %s\n' "Puerto TCP de la instancia CDC:" "$cdcport (cualquier puerto libre del host del motor IIDR)"
  printf '  %-34s %s\n' "Informix server (INFORMIXSERVER):" "$SERVERNAME"
  printf '  %-34s %s\n' "Host / IP:"                      "$HOST"
  printf '  %-34s %s\n' "Puerto Informix:"                "$PORT"
  printf '  %-34s %s\n' "Base de datos:"                  "$db"
  printf '  %-34s %s\n' "Usuario:"                        "$CDC_USER"
  if [[ "$SHOW_PASS" == "yes" ]]; then printf '  %-34s %s\n' "Contraseña:" "${PASS_VAL:-<no registrada>}"
  else printf '  %-34s %s\n' "Contraseña:" "(ver $CREDENTIALS_FILE o use --show-password)"; fi
  printf '  %-34s %s\n' "URL JDBC:"                       "$(jdbc_url "$db")"
}

print_env() {
  printf 'INFORMIX_HOST=%s\nINFORMIX_PORT=%s\nINFORMIXSERVER=%s\nINFORMIX_USER=%s\n' "$HOST" "$PORT" "$SERVERNAME" "$CDC_USER"
  role_has_source && printf 'SOURCE_DB=%s\nSOURCE_JDBC_URL=%s\n' "$SRC_DB" "$(jdbc_url "$SRC_DB")"
  role_has_target && printf 'TARGET_DB=%s\nTARGET_JDBC_URL=%s\n' "$TGT_DB" "$(jdbc_url "$TGT_DB")"
  printf 'CDC_API_DB=syscdcv1\n'
  [[ -f "$JDBC_JAR" ]] && printf 'JDBC_DRIVER=%s\n' "$JDBC_JAR"
  return 0
}

run_tests() {
  header "Pruebas de conectividad"
  local fails=0 db rc
  if (exec 3<>"/dev/tcp/${HOST}/${PORT}") 2>/dev/null; then ok "TCP ${HOST}:${PORT}"; else err "TCP ${HOST}:${PORT} no responde"; fails=$((fails + 1)); fi
  is_online && ok "Motor On-Line" || { err "Motor fuera de línea"; return 1; }
  local dbs=(syscdcv1)
  role_has_source && dbs+=("$SRC_DB")
  role_has_target && dbs+=("$TGT_DB")
  for db in "${dbs[@]}"; do
    rc=0; ifx_query "$db" "SELECT COUNT(*) FROM systables WHERE tabid = 1" >/dev/null 2>&1 || rc=$?
    if (( rc == 0 )); then ok "Acceso SQL a '$db'"; else err "No se pudo abrir '$db'"; fails=$((fails + 1)); fi
  done
  (( fails == 0 ))
}

if [[ "$AS_ENV" == "yes" ]]; then print_env; exit 0; fi

header "Valores de conexión para IIDR (CDC Replication Engine for Informix 11.4)"
if [[ "$HOST" == 127.* ]]; then
  warn "El servidor escucha solo en loopback: use --host o LISTEN_ADDR si el motor IIDR corre en otro equipo."
fi
role_has_source && print_block "SOURCE" "$SRC_DB" "ifx_source" "11001"
role_has_target && print_block "TARGET" "$TGT_DB" "ifx_target" "11002"

header "Notas"
info "Base de la API CDC (solo lectura de logs; la usa el motor IIDR): syscdcv1"
if [[ -f "$JDBC_JAR" ]]; then info "Driver JDBC del servidor: $JDBC_JAR (cópielo si su engine IIDR lo requiere)"
else info "No se encontró $JDBC_JAR en este servidor; use el driver que provee su engine IIDR o IBM."; fi
info "Si source y target comparten este servidor, cree DOS instancias CDC (una por base) con puertos distintos."
info "Los nombres/pasos exactos de dmconfigurets pueden variar según el build de IIDR: consulte docs/IIDR-SOURCE-TARGET.md."

if [[ "$DO_TEST" == "yes" ]]; then run_tests || exit 1; fi
