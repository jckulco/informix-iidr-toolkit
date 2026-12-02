#!/usr/bin/env bash
# =============================================================================
# lib/common.sh — Funciones compartidas del Informix 12.10 IIDR Toolkit
#
# Este archivo se carga con `source` desde los demás scripts. No se ejecuta solo.
# El script que lo carga debe definir TOOLKIT_ROOT (raíz del repositorio).
#
# Contenido:
#   1. Salida / logging
#   2. Configuración (defaults + toolkit.conf + variables de entorno)
#   3. Validaciones
#   4. Utilidades de SO (paquetes, red, credenciales)
#   5. Utilidades de Informix (as_ifx, SQL, onconfig, sqlhosts, estado del motor)
# =============================================================================

# shellcheck disable=SC2034  # variables consumidas por los scripts que cargan esta librería
if [[ -n "${_IIDR_TK_COMMON:-}" ]]; then return 0; fi
_IIDR_TK_COMMON=1

TK_VERSION="1.0.7"

# Los directorios y archivos del toolkit deben ser legibles por el usuario del motor aunque root use umask 077
# (frecuente en servidores endurecidos). Los secretos se protegen con chmod explícito (credenciales, bitácoras).
umask 022
: "${TOOLKIT_ROOT:?TOOLKIT_ROOT debe estar definido antes de cargar common.sh}"

# -----------------------------------------------------------------------------
# 1. SALIDA / LOGGING
# -----------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
  C_RED=$'\033[0;31m'; C_GREEN=$'\033[0;32m'; C_YELLOW=$'\033[1;33m'
  C_BLUE=$'\033[0;34m'; C_CYAN=$'\033[0;36m'; C_BOLD=$'\033[1m'; C_RST=$'\033[0m'
else
  C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''; C_CYAN=''; C_BOLD=''; C_RST=''
fi

_ts()    { date '+%H:%M:%S'; }
info()   { printf '%s[%s] [INFO]%s  %s\n'  "$C_CYAN"   "$(_ts)" "$C_RST" "$*"; }
ok()     { printf '%s[%s] [ OK ]%s  %s\n'  "$C_GREEN"  "$(_ts)" "$C_RST" "$*"; }
warn()   { printf '%s[%s] [WARN]%s  %s\n'  "$C_YELLOW" "$(_ts)" "$C_RST" "$*"; }
err()    { printf '%s[%s] [ERR ]%s  %s\n'  "$C_RED"    "$(_ts)" "$C_RST" "$*" >&2; }
die()    { err "$*"; exit 1; }
header() { printf '\n%s==> %s%s\n' "$C_BLUE$C_BOLD" "$*" "$C_RST"; }
step()   { printf '\n%s[%s/%s] %s%s\n' "$C_BLUE$C_BOLD" "$1" "$2" "$3" "$C_RST"; }

LOG_FILE=""
_CLEANUP_PATHS=()

# setup_logging NOMBRE — duplica stdout/stderr a un log (sin códigos ANSI, modo 600)
setup_logging() {
  local name="$1" dir
  if [[ $EUID -eq 0 ]]; then dir="/var/log/informix-toolkit"
  else dir="${HOME:-/tmp}/.informix-toolkit/logs"; fi
  mkdir -p "$dir" 2>/dev/null || dir="/tmp"
  chmod 700 "$dir" 2>/dev/null || true
  LOG_FILE="$dir/${name}_$(date +%Y%m%d_%H%M%S).log"
  : > "$LOG_FILE"; chmod 600 "$LOG_FILE"
  exec > >(tee >(sed -u $'s/\033\\[[0-9;]*m//g' >> "$LOG_FILE")) 2>&1
}

_on_exit() {
  local p
  for p in "${_CLEANUP_PATHS[@]:-}"; do
    [[ -n "$p" && -e "$p" ]] && rm -rf -- "$p"
  done
  # da tiempo a que tee/sed vacíen el log
  [[ -n "$LOG_FILE" ]] && sleep 0.3
  return 0
}
trap _on_exit EXIT

register_cleanup() { _CLEANUP_PATHS+=("$1"); }

_on_err() {
  local line="$1" cmd="$2"
  err "Falló la línea $line (comando: $cmd)."
  [[ -n "$LOG_FILE" ]] && err "Bitácora: $LOG_FILE"
}
enable_err_trap() { set -E; trap '_on_err "$LINENO" "$BASH_COMMAND"' ERR; }

# confirm "mensaje" — respeta ASSUME_YES=yes; sin TTY y sin ASSUME_YES => falla
confirm() {
  local msg="$1" ans
  if [[ "${ASSUME_YES:-no}" == "yes" ]]; then return 0; fi
  if [[ ! -t 0 ]]; then
    err "Se requiere confirmación interactiva ('$msg'). Use --yes / ASSUME_YES=yes."
    return 1
  fi
  read -r -p "$msg [escriba SI para continuar]: " ans
  [[ "$ans" == "SI" ]]
}

# -----------------------------------------------------------------------------
# 2. CONFIGURACIÓN
# -----------------------------------------------------------------------------
# Todas las variables configurables. Precedencia: entorno > toolkit.conf > default.
CONFIG_VARS=(
  MEDIA_DIR IDS_MEDIA LIC_MEDIA LICENSE_MODE EXPECTED_EDITION FORCE_LICENSE
  STAGE_DIR KEEP_STAGE SKIP_PREREQ_CHECK SKIP_PACKAGES
  INFORMIXDIR IFX_USER IFX_GROUP IFX_UID IFX_GID IFX_HOME IFX_PASS CREDENTIALS_FILE
  SERVERNAME SERVERNUM PORT LISTEN_ADDR DB_LOCALE CLIENT_LOCALE
  DATA_DIR ROOT_SIZE_MB DATA_SIZE_MB SBSPACE_SIZE_MB TEMP_SIZE_MB
  LOGFILES LOGSIZE_MB PHYSFILE_MB EXTRA_ONCONFIG DB_DBSPACE
  TUNE_OS OPEN_FIREWALL
  ROLE SRC_DB TGT_DB CDC_USER CDC_PASS CREATE_DEMO_SCHEMA ENABLE_FULLROWLOGGING
  ASSUME_YES FORCE_REINIT
)

apply_defaults() {
  : "${MEDIA_DIR:=/opt/ifx_media}"
  : "${IDS_MEDIA:=}"
  : "${LIC_MEDIA:=}"
  : "${LICENSE_MODE:=auto}"            # auto | required | skip
  : "${EXPECTED_EDITION:=}"
  : "${FORCE_LICENSE:=no}"
  : "${STAGE_DIR:=/opt/informix_stage}"
  : "${KEEP_STAGE:=no}"
  : "${SKIP_PREREQ_CHECK:=no}"
  : "${SKIP_PACKAGES:=no}"

  : "${INFORMIXDIR:=/opt/informix}"
  : "${IFX_USER:=informix}"
  : "${IFX_GROUP:=informix}"
  : "${IFX_UID:=}"
  : "${IFX_GID:=}"
  : "${IFX_HOME:=/home/${IFX_USER}}"
  : "${IFX_PASS:=}"
  : "${CREDENTIALS_FILE:=/root/.informix-toolkit/credentials}"

  : "${SERVERNAME:=ifxcdc}"
  : "${SERVERNUM:=1}"
  : "${PORT:=9088}"
  : "${LISTEN_ADDR:=auto}"
  : "${DB_LOCALE:=en_US.utf8}"
  : "${CLIENT_LOCALE:=${DB_LOCALE}}"

  : "${DATA_DIR:=/data/informix}"
  : "${ROOT_SIZE_MB:=1536}"
  : "${DATA_SIZE_MB:=2048}"
  : "${SBSPACE_SIZE_MB:=1024}"
  : "${TEMP_SIZE_MB:=512}"
  : "${LOGFILES:=8}"
  : "${LOGSIZE_MB:=50}"
  : "${PHYSFILE_MB:=200}"
  : "${EXTRA_ONCONFIG:=}"
  : "${DB_DBSPACE:=datadbs1}"

  : "${TUNE_OS:=yes}"
  : "${OPEN_FIREWALL:=auto}"

  : "${ROLE:=both}"                    # source | target | both
  : "${SRC_DB:=cdcsrc}"
  : "${TGT_DB:=cdctgt}"
  : "${CDC_USER:=${IFX_USER}}"
  : "${CDC_PASS:=}"
  : "${CREATE_DEMO_SCHEMA:=yes}"
  : "${ENABLE_FULLROWLOGGING:=yes}"

  : "${ASSUME_YES:=no}"
  : "${FORCE_REINIT:=no}"

  ONCONFIG_FILE="onconfig.${SERVERNAME}"
}

# _check_conf_safe ARCHIVO — el .conf se carga con `source`; exige dueño root/actual
_check_conf_safe() {
  local f="$1" owner mode
  owner="$(stat -c '%u' "$f")"; mode="$(stat -c '%a' "$f")"
  if [[ "$owner" != "0" && "$owner" != "$EUID" ]]; then
    die "El archivo de configuración '$f' no pertenece a root ni al usuario actual."
  fi
  if (( (8#$mode & 8#022) != 0 )); then
    die "El archivo de configuración '$f' es escribible por grupo/otros (modo $mode). Use: chmod 600 '$f'"
  fi
}

# load_config — aplica precedencia entorno > archivo > default
load_config() {
  local conf="${TOOLKIT_CONF:-$TOOLKIT_ROOT/config/toolkit.conf}" v
  declare -A _env_saved=()
  for v in "${CONFIG_VARS[@]}"; do
    if [[ -n "${!v+x}" ]]; then _env_saved[$v]="${!v}"; fi
  done
  if [[ -f "$conf" && ! -r "$conf" ]]; then
    printf 'AVISO: no se puede leer %s (¿modo 600 y usuario sin privilegios?); se usan defaults/entorno.\n' "$conf" >&2
  fi
  if [[ -f "$conf" && -r "$conf" ]]; then
    _check_conf_safe "$conf"
    # shellcheck disable=SC1090
    source "$conf"
    CONF_LOADED="$conf"
  else
    CONF_LOADED=""
  fi
  for v in "${!_env_saved[@]}"; do printf -v "$v" '%s' "${_env_saved[$v]}"; done
  apply_defaults
  # Si CDC_USER no se definió y el usuario del motor es el default, comparten credencial
  export_config
}

export_config() { local v; for v in "${CONFIG_VARS[@]}"; do export "${v?}"; done; }

# -----------------------------------------------------------------------------
# 3. VALIDACIONES
# -----------------------------------------------------------------------------
valid_ident()  { [[ "$1" =~ ^[a-z][a-z0-9_]{0,127}$ ]]; }
valid_uint()   { [[ "$1" =~ ^[0-9]+$ ]]; }
valid_port()   { [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 )); }
valid_osuser() { [[ "$1" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; }
valid_path()   { [[ "$1" =~ ^/[A-Za-z0-9._/+-]*$ ]]; }
valid_locale() { [[ "$1" =~ ^[A-Za-z0-9_.@-]+$ ]]; }
valid_addr()   { [[ "$1" == "auto" || "$1" =~ ^[A-Za-z0-9._:-]+$ ]]; }
valid_yesno()  { [[ "$1" == "yes" || "$1" == "no" ]]; }

# validate_config — aborta con mensaje claro ante valores peligrosos o inválidos.
# Los valores se interpolan en comandos `su -c`, por eso se validan estrictamente.
validate_config() {
  local v
  for v in MEDIA_DIR STAGE_DIR INFORMIXDIR DATA_DIR IFX_HOME; do
    valid_path "${!v}" || die "$v='${!v}' inválido: use una ruta absoluta con [A-Za-z0-9._/+-]."
  done
  for v in IDS_MEDIA LIC_MEDIA; do
    if [[ -n "${!v}" ]]; then valid_path "${!v}" || die "$v='${!v}' inválido (ruta absoluta sin espacios ni metacaracteres)."; fi
  done
  valid_osuser "$IFX_USER"  || die "IFX_USER='$IFX_USER' inválido."
  valid_osuser "$IFX_GROUP" || die "IFX_GROUP='$IFX_GROUP' inválido."
  valid_osuser "$CDC_USER"  || die "CDC_USER='$CDC_USER' inválido."
  valid_ident  "$SERVERNAME" || die "SERVERNAME='$SERVERNAME' inválido: minúsculas, dígitos y _ (debe iniciar con letra)."
  valid_ident  "$SRC_DB"     || die "SRC_DB='$SRC_DB' inválido: minúsculas, dígitos y _ (debe iniciar con letra)."
  valid_ident  "$TGT_DB"     || die "TGT_DB='$TGT_DB' inválido: minúsculas, dígitos y _ (debe iniciar con letra)."
  valid_ident  "$DB_DBSPACE" || die "DB_DBSPACE='$DB_DBSPACE' inválido."
  [[ "$SRC_DB" != "$TGT_DB" ]] || die "SRC_DB y TGT_DB deben ser distintos."
  valid_port "$PORT" || die "PORT='$PORT' inválido."
  valid_uint "$SERVERNUM" && (( SERVERNUM <= 255 )) || die "SERVERNUM='$SERVERNUM' inválido (0-255)."
  valid_addr "$LISTEN_ADDR" || die "LISTEN_ADDR='$LISTEN_ADDR' inválido."
  valid_locale "$DB_LOCALE" || die "DB_LOCALE inválido."
  valid_locale "$CLIENT_LOCALE" || die "CLIENT_LOCALE inválido."
  for v in ROOT_SIZE_MB DATA_SIZE_MB SBSPACE_SIZE_MB TEMP_SIZE_MB LOGFILES LOGSIZE_MB PHYSFILE_MB; do
    valid_uint "${!v}" && (( ${!v} > 0 )) || die "$v='${!v}' debe ser un entero positivo."
  done
  [[ -z "$IFX_UID" ]] || valid_uint "$IFX_UID" || die "IFX_UID inválido."
  [[ -z "$IFX_GID" ]] || valid_uint "$IFX_GID" || die "IFX_GID inválido."
  case "$ROLE" in source|target|both) ;; *) die "ROLE='$ROLE' inválido (source|target|both).";; esac
  case "$LICENSE_MODE" in auto|required|skip) ;; *) die "LICENSE_MODE='$LICENSE_MODE' inválido (auto|required|skip).";; esac
  for v in KEEP_STAGE SKIP_PREREQ_CHECK SKIP_PACKAGES FORCE_LICENSE TUNE_OS CREATE_DEMO_SCHEMA ENABLE_FULLROWLOGGING ASSUME_YES FORCE_REINIT; do
    valid_yesno "${!v}" || die "$v='${!v}' debe ser yes o no."
  done
  case "$OPEN_FIREWALL" in auto|yes|no) ;; *) die "OPEN_FIREWALL='$OPEN_FIREWALL' inválido (auto|yes|no).";; esac
  if [[ -n "$EXTRA_ONCONFIG" ]]; then
    local pair
    local IFS=';'
    for pair in $EXTRA_ONCONFIG; do
      [[ "$pair" =~ ^[A-Z_0-9]+=[A-Za-z0-9_.,:/+@=\ -]*$ ]] || die "EXTRA_ONCONFIG: entrada inválida '$pair' (formato PARAMETRO=valor;PARAMETRO=valor)."
    done
  fi
}

# role_has_source / role_has_target
role_has_source() { [[ "$ROLE" == "source" || "$ROLE" == "both" ]]; }
role_has_target() { [[ "$ROLE" == "target" || "$ROLE" == "both" ]]; }

# -----------------------------------------------------------------------------
# 4. UTILIDADES DE SO
# -----------------------------------------------------------------------------
require_root() { [[ $EUID -eq 0 ]] || die "Este script debe ejecutarse como root (use sudo)."; }

# os_family -> rhel | debian | other
os_family() {
  local id="" like=""
  if [[ -r /etc/os-release ]]; then
    id="$(. /etc/os-release; echo "${ID:-}")"
    like="$(. /etc/os-release; echo "${ID_LIKE:-}")"
  fi
  case " $id $like " in
    *" rhel "*|*" centos "*|*" fedora "*|*" rocky "*|*" almalinux "*|*" ol "*) echo rhel ;;
    *" debian "*|*" ubuntu "*) echo debian ;;
    *) echo other ;;
  esac
}
os_version_id() { ( . /etc/os-release 2>/dev/null; echo "${VERSION_ID:-0}" ); }
os_major()      { local v; v="$(os_version_id)"; echo "${v%%.*}"; }

PKG_MGR=""
detect_pkg_mgr() {
  if   command -v dnf     >/dev/null 2>&1; then PKG_MGR=dnf
  elif command -v yum     >/dev/null 2>&1; then PKG_MGR=yum
  elif command -v apt-get >/dev/null 2>&1; then PKG_MGR=apt
  else PKG_MGR=""; fi
}

# pkg_install PAQUETE — instala un paquete; devuelve el código del gestor
pkg_install() {
  case "$PKG_MGR" in
    dnf|yum) "$PKG_MGR" -y -q install "$1" ;;
    apt)     DEBIAN_FRONTEND=noninteractive apt-get -y -qq install "$1" ;;
    *)       return 1 ;;
  esac
}
# pkg_try PAQ... — intenta cada uno; avisa si alguno no existe en la distro
pkg_try() { local p; for p in "$@"; do pkg_install "$p" >/dev/null 2>&1 || warn "Paquete '$p' no disponible (se continúa)."; done; }
# pkg_any PAQ... — instala el primero que funcione
pkg_any() { local p; for p in "$@"; do if pkg_install "$p" >/dev/null 2>&1; then echo "$p"; return 0; fi; done; return 1; }

# detect_host_ip — IP de salida por defecto (no depende de internet, solo de la tabla de rutas)
detect_host_ip() {
  local ip=""
  if command -v ip >/dev/null 2>&1; then
    ip="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')" || true
  fi
  if [[ -z "$ip" ]]; then ip="$(hostname -I 2>/dev/null | awk '{print $1}')" || true; fi
  printf '%s' "${ip:-127.0.0.1}"
}

# resolve_listen_addr — fija EFFECTIVE_LISTEN_ADDR
resolve_listen_addr() {
  if [[ "$LISTEN_ADDR" == "auto" ]]; then EFFECTIVE_LISTEN_ADDR="$(detect_host_ip)"
  else EFFECTIVE_LISTEN_ADDR="$LISTEN_ADDR"; fi
}

# port_listening PUERTO — 0 si hay un listener TCP local en ese puerto (ss o, si no existe, /proc/net/tcp)
port_listening() {
  local port="$1" out hex
  if command -v ss >/dev/null 2>&1; then
    out="$(ss -ltn 2>/dev/null | awk 'NR>1 {print $4}' || true)"
    grep -qE "[:.]${port}\$" <<<"$out"
    return
  fi
  hex="$(printf '%04X' "$port")"
  local files=() f
  for f in /proc/net/tcp /proc/net/tcp6; do [[ -r "$f" ]] && files+=("$f"); done   # mawk aborta si falta un archivo
  (( ${#files[@]} > 0 )) || return 1
  awk -v h=":$hex" '$4 == "0A" && substr($2, length($2) - 4) == h { f = 1 } END { exit !f }' "${files[@]}"
}

# free_mb RUTA — MB libres del filesystem que contiene RUTA (o su primer ancestro existente)
free_mb() {
  local p="$1"
  while [[ ! -e "$p" && "$p" != "/" ]]; do p="$(dirname "$p")"; done
  df -Pm "$p" 2>/dev/null | awk 'NR==2 {print $4}'
}

# rand_hex N — N caracteres hex aleatorios (sin pipes que provoquen SIGPIPE)
rand_hex() {
  local n="$1" s
  s="$(head -c "$(( (n + 1) / 2 ))" /dev/urandom | od -An -tx1 | tr -d ' \n')"
  printf '%s' "${s:0:$n}"
}

# --- credenciales ---
_cred_get() { [[ -r "$CREDENTIALS_FILE" ]] && sed -n "s/^$1=//p" "$CREDENTIALS_FILE" | head -1; return 0; }

_cred_set() {  # _cred_set CLAVE VALOR
  local k="$1" v="$2" tmp
  mkdir -p "$(dirname "$CREDENTIALS_FILE")"; chmod 700 "$(dirname "$CREDENTIALS_FILE")"
  tmp="$(mktemp "${CREDENTIALS_FILE}.XXXXXX")"
  if [[ -f "$CREDENTIALS_FILE" ]]; then grep -v "^${k}=" "$CREDENTIALS_FILE" > "$tmp" || true; fi
  printf '%s=%s\n' "$k" "$v" >> "$tmp"
  chmod 600 "$tmp"; mv -f "$tmp" "$CREDENTIALS_FILE"
}

# resolve_ifx_credentials — IFX_PASS: entorno/conf > archivo de credenciales > aleatoria
resolve_ifx_credentials() {
  local stored
  if [[ -z "$IFX_PASS" ]]; then
    stored="$(_cred_get IFX_PASS)"
    if [[ -n "$stored" ]]; then IFX_PASS="$stored"; else IFX_PASS="$(rand_hex 24)"; fi
  fi
  [[ "$IFX_PASS" != *$'\n'* ]] || die "IFX_PASS no puede contener saltos de línea."
  _cred_set IFX_USER "$IFX_USER"; _cred_set IFX_PASS "$IFX_PASS"
  export IFX_PASS
}

# resolve_cdc_credentials — CDC_PASS (si CDC_USER == IFX_USER comparte la contraseña del motor)
resolve_cdc_credentials() {
  local stored
  if [[ "$CDC_USER" == "$IFX_USER" ]]; then
    CDC_PASS="${IFX_PASS:-$(_cred_get IFX_PASS)}"
  else
    if [[ -z "$CDC_PASS" ]]; then
      stored="$(_cred_get CDC_PASS)"
      if [[ -n "$stored" ]]; then CDC_PASS="$stored"; else CDC_PASS="$(rand_hex 24)"; fi
    fi
    [[ "$CDC_PASS" != *$'\n'* ]] || die "CDC_PASS no puede contener saltos de línea."
    _cred_set CDC_USER "$CDC_USER"; _cred_set CDC_PASS "$CDC_PASS"
  fi
  export CDC_PASS
}

# ensure_os_user USUARIO PASS GRUPO_PRIMARIO [UID] [HOME]
ensure_os_user() {
  local u="$1" p="$2" g="$3" uid="${4:-}" home="${5:-}" args=()
  if ! id "$u" >/dev/null 2>&1; then
    args=(-m -g "$g" -s /bin/bash)
    [[ -n "$uid" ]] && args+=(-u "$uid")
    [[ -n "$home" ]] && args+=(-d "$home")
    useradd "${args[@]}" "$u"
    ok "Usuario '$u' creado."
  fi
  printf '%s:%s\n' "$u" "$p" | chpasswd
}

# -----------------------------------------------------------------------------
# 5. UTILIDADES DE INFORMIX
# -----------------------------------------------------------------------------
# as_ifx "comando" — ejecuta con el entorno de login del usuario del motor (stdin se conserva)
as_ifx() {
  if [[ "$(id -un)" == "$IFX_USER" ]]; then bash -lc "$1"
  else su -s /bin/bash - "$IFX_USER" -c "$1"; fi
}

TK_WORKDIR=""
workdir() {
  if [[ -z "$TK_WORKDIR" ]]; then
    TK_WORKDIR="$(mktemp -d /var/tmp/ifxtk.XXXXXX)"
    chmod 1777 "$TK_WORKDIR"
    register_cleanup "$TK_WORKDIR"
  fi
  printf '%s' "$TK_WORKDIR"
}

# ifx_sql BASE — SQL por stdin; imprime la salida; devuelve 1 si dbaccess reporta error
ifx_sql() {
  local db="$1" out rc=0
  out="$(as_ifx "dbaccess '$db' -" 2>&1)" || rc=$?
  if (( rc != 0 )) || grep -qE 'Error in line|ISAM error' <<<"$out"; then
    printf '%s\n' "$out" >&2
    return 1
  fi
  printf '%s\n' "$out"
}

# ifx_sql_try BASE — igual, pero un error solo se registra como advertencia
ifx_sql_try() {
  local db="$1" out rc=0
  out="$(ifx_sql "$db" 2>&1)" || rc=$?
  if (( rc != 0 )); then warn "SQL con error (ignorado):"; printf '%s\n' "$out" | sed 's/^/        /'; return 1; fi
  printf '%s\n' "$out"
}

# ifx_query BASE "SELECT ..." — imprime las filas (columnas separadas por |)
ifx_query() {
  local db="$1" q="$2" f out rc=0
  f="$(workdir)/q.$$.$RANDOM"
  out="$(printf "UNLOAD TO '%s' DELIMITER '|'\n%s;\n" "$f" "$q" | as_ifx "dbaccess '$db' -" 2>&1)" || rc=$?
  if (( rc != 0 )) || grep -qE 'Error in line|ISAM error' <<<"$out"; then
    printf '%s\n' "$out" >&2; rm -f "$f"; return 1
  fi
  if [[ -f "$f" ]]; then sed 's/|$//' "$f"; rm -f "$f"; fi
  return 0
}

# int_norm VALOR — normaliza una salida numérica de dbaccess ("5", " 5 ", "5.0", "5|") a un entero; vacío si no lo es
int_norm() {
  local v="${1%%$'\n'*}"; v="${v%%|*}"; v="${v//[[:space:]]/}"; v="${v%%.*}"
  [[ "$v" =~ ^[0-9]+$ ]] && printf '%s' "$v"
  return 0
}
# ifx_count BASE CONSULTA — ejecuta un SELECT COUNT(*) y devuelve un entero (rc 1 si falla o no es numérico)
ifx_count() {
  local raw n
  raw="$(ifx_query "$1" "$2")" || return 1
  n="$(int_norm "$raw")"
  [[ -n "$n" ]] || return 1
  printf '%s' "$n"
}

db_exists() { local r; r="$(ifx_query sysmaster "SELECT name FROM sysdatabases WHERE name = '$1'")" || return 2; [[ -n "$r" ]]; }

# engine_rc — código de salida de `onstat -` (5 = On-Line)
engine_rc() { as_ifx 'onstat - >/dev/null 2>&1; echo "RC=$?"' 2>/dev/null | sed -n 's/^RC=//p' | tail -1; }
is_online() { local rc; rc="$(engine_rc || true)"; [[ "$rc" == "5" ]]; }
wait_online() {  # wait_online [SEGUNDOS]
  local max="${1:-180}" i
  for ((i = 0; i < max; i += 2)); do
    if is_online; then return 0; fi
    sleep 2
  done
  return 1
}
online_log_tail() { tail -n "${1:-40}" "$INFORMIXDIR/tmp/online.log" 2>/dev/null | sed 's/^/    | /' || true; }

# --- onconfig ---
# set_onconfig PARAM VALOR ARCHIVO — reemplaza la línea de un parámetro de una sola línea
# (no usar con parámetros repetibles como VPCLASS o BUFFERPOOL)
set_onconfig() {
  local p="$1" v="$2" f="$3" tmp
  tmp="$(mktemp)"
  P="$p" V="$v" awk '
    BEGIN { p = ENVIRON["P"]; v = ENVIRON["V"]; done = 0 }
    /^[[:space:]]*#/ { print; next }
    $1 == p { if (!done) { print p " " v; done = 1 } ; next }
    { print }
    END { if (!done) print p " " v }
  ' "$f" > "$tmp"
  cat "$tmp" > "$f"; rm -f "$tmp"
}
get_onconfig() { awk -v p="$1" '/^[[:space:]]*#/ {next} $1 == p {print $2; exit}' "$2"; }

# apply_extra_onconfig ARCHIVO — aplica EXTRA_ONCONFIG="A=1;B=2"
apply_extra_onconfig() {
  local f="$1" pair
  [[ -n "${EXTRA_ONCONFIG:-}" ]] || return 0
  local IFS=';'
  for pair in $EXTRA_ONCONFIG; do
    [[ -n "$pair" ]] || continue
    set_onconfig "${pair%%=*}" "${pair#*=}" "$f"
    info "onconfig: ${pair%%=*} = ${pair#*=}"
  done
}

# set_sqlhosts_entry ARCHIVO NOMBRE PROTOCOLO HOST SERVICIO — reemplaza o agrega la entrada
set_sqlhosts_entry() {
  local f="$1" name="$2" proto="$3" host="$4" svc="$5" tmp
  tmp="$(mktemp)"
  [[ -f "$f" ]] && grep -vE "^${name}[[:space:]]" "$f" > "$tmp" || true
  printf '%s\t%s\t%s\t%s\n' "$name" "$proto" "$host" "$svc" >> "$tmp"
  cat "$tmp" > "$f"; rm -f "$tmp"
}

# --- permisos y espacios ---
# fix_permissions — deja INFORMIXDIR como exige Informix:
#  * propiedad de informix, sin escritura de grupo/otros en la raíz ni en etc (si no: "path is not trusted")
#  * oninit setuid root (6755 root:informix): sin esto el motor corre como "Private Server" y no
#    autentica usuarios remotos. Debe reaplicarse tras CUALQUIER chown -R sobre INFORMIXDIR.
fix_permissions() {
  chown -R "$IFX_USER:$IFX_GROUP" "$INFORMIXDIR"
  chmod 755 "$INFORMIXDIR"
  [[ -d "$INFORMIXDIR/etc" ]] && chmod g-w,o-w "$INFORMIXDIR/etc"
  mkdir -p "$INFORMIXDIR/tmp"; chown "$IFX_USER:$IFX_GROUP" "$INFORMIXDIR/tmp"
  if [[ -f "$INFORMIXDIR/bin/oninit" ]]; then
    chown root:"$IFX_GROUP" "$INFORMIXDIR/bin/oninit"
    chmod 6755 "$INFORMIXDIR/bin/oninit"
  fi
}

# prepare_data_dir — crea DATA_DIR y subdirectorios; garantiza que el usuario del motor pueda atravesar la ruta
prepare_data_dir() {
  local d
  mkdir -p "$DATA_DIR/backup" "$DATA_DIR/logbackup"
  d="$(dirname "$DATA_DIR")"
  while [[ "$d" != "/" && "$d" != "." ]]; do chmod o+x "$d" 2>/dev/null || true; d="$(dirname "$d")"; done
  chown "$IFX_USER:$IFX_GROUP" "$DATA_DIR" "$DATA_DIR/backup" "$DATA_DIR/logbackup"
  chmod 770 "$DATA_DIR"
  # ontape rechaza directorios de archivo con permisos de grupo ("Bad READ/WRITE permissions")
  chmod 700 "$DATA_DIR/backup" "$DATA_DIR/logbackup"
}

# make_chunk RUTA — crea el archivo del chunk con el modo que exige el motor (660, informix:informix)
make_chunk() {
  [[ -f "$1" ]] || touch "$1"
  chown "$IFX_USER:$IFX_GROUP" "$1"; chmod 660 "$1"
}

# has_space NOMBRE — ¿existe el dbspace/sbspace en el motor en línea?
has_space() { local o; o="$(as_ifx 'onstat -d' 2>/dev/null || true)"; grep -qw -- "$1" <<<"$o"; }

# --- versión / edición ---
# ifx_build_version — p. ej. 12.10.FC15W1 (vacío si no se puede determinar)
ifx_build_version() {
  # Entorno explícito: esta función se usa antes de que exista ~/.informix_env (fase de licencia).
  as_ifx "export INFORMIXDIR='$INFORMIXDIR' INFORMIXSERVER='$SERVERNAME' ONCONFIG='onconfig.$SERVERNAME' INFORMIXSQLHOSTS='$INFORMIXDIR/etc/sqlhosts'; export PATH=\"\$INFORMIXDIR/bin:\$PATH\"; onstat -V 2>&1" 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[A-Z]{2}[0-9]+[A-Za-z0-9]*' | head -1 || true
}
# edition_suffix VERSION — letras finales tras FCnn[Wn][Xn] (DE, IE, WE, EE, AEE, E, …)
edition_suffix() {
  local v="$1"
  if [[ "$v" =~ ^[0-9]+\.[0-9]+\.[A-Z]{2}[0-9]+(W[0-9]+)?(X[0-9]+)?([A-Z]*)$ ]]; then printf '%s' "${BASH_REMATCH[3]}"; fi
}
edition_name() {
  case "$1" in
    DE)  echo "Developer" ;;           IE)  echo "Innovator-C" ;;
    WE)  echo "Workgroup" ;;           EE)  echo "Enterprise" ;;
    AEE) echo "Advanced Enterprise" ;; ADE) echo "Advanced Developer" ;;
    E)   echo "Express" ;;             '')  echo "sin sufijo (build genérico)" ;;
    *)   echo "sufijo '$1' (no catalogado)" ;;
  esac
}

# find_java — JVM para el edition installer: la embebida de Informix o la del sistema
find_java() {
  if [[ -x "$INFORMIXDIR/jvm/jre/bin/java" ]]; then printf '%s' "$INFORMIXDIR/jvm/jre/bin/java"
  elif command -v java >/dev/null 2>&1; then command -v java
  else return 1; fi
}

# --- medios de instalación ---
# unpack_nested DIR — descomprime .zip/.tar/.tar.gz/.tgz de forma recursiva (hasta 4 niveles)
unpack_nested() {
  local dir="$1" t found d
  for _ in 1 2 3 4; do
    found=0
    while IFS= read -r t; do
      [[ -e "$t.done" ]] && continue
      d="$t.x"; mkdir -p "$d"
      case "$t" in
        *.zip)         unzip -oq "$t" -d "$d" ;;
        *.tar)         tar --no-same-owner -xf  "$t" -C "$d" ;;
        *.tar.gz|*.tgz) tar --no-same-owner -xzf "$t" -C "$d" ;;
      esac
      touch "$t.done"; found=1
    done < <(find "$dir" -type f \( -name '*.tar' -o -name '*.tar.gz' -o -name '*.tgz' -o -name '*.zip' \) 2>/dev/null | sort)
    [[ $found -eq 1 ]] || break
  done
}

# list_media_candidates PATRÓN... — archivos de MEDIA_DIR cuyo nombre coincide (sin distinguir mayúsculas)
list_media_candidates() {
  local pat
  [[ -d "$MEDIA_DIR" ]] || return 0
  for pat in "$@"; do
    find "$MEDIA_DIR" -maxdepth 2 -type f -iname "$pat" 2>/dev/null
  done | sort -u
}

# detect_ids_media — imprime la ruta del instalador del servidor (o falla)
detect_ids_media() {
  local c list=()
  if [[ -n "$IDS_MEDIA" ]]; then
    [[ -e "$IDS_MEDIA" ]] || return 1
    printf '%s' "$IDS_MEDIA"; return 0
  fi
  while IFS= read -r c; do
    case "$(basename "$c" | tr '[:upper:]' '[:lower:]')" in
      *edition*|*lic*|*csdk*|*client*|*.done|*.log|*.txt|*.md5|*.sha*) continue ;;
    esac
    list+=("$c")
  done < <(list_media_candidates '*12.10*.tar' '*12.10*.tar.gz' '*12.10*.tgz' '*12.10*.zip' 'iif.*.tar' 'ids*12.10*')
  if (( ${#list[@]} == 1 )); then printf '%s' "${list[0]}"; return 0; fi
  if (( ${#list[@]} > 1 )); then
    printf '%s\n' "${list[@]}" >&2; return 2
  fi
  return 1
}

# detect_license_media — imprime la ruta del paquete de licencia/edición (vacío si no hay)
detect_license_media() {
  local c list=()
  if [[ -n "$LIC_MEDIA" ]]; then
    [[ -e "$LIC_MEDIA" ]] || return 1
    printf '%s' "$LIC_MEDIA"; return 0
  fi
  while IFS= read -r c; do list+=("$c"); done < <(list_media_candidates '*_edition*.jar' '*edition*.zip' '*_LIC_*.zip' '*license*.zip' '*lic_ins*')
  if (( ${#list[@]} >= 1 )); then printf '%s' "${list[0]}"; return 0; fi
  return 1
}

# pick_edition_jar DIR — elige el .jar de edición según la precedencia documentada por IBM
pick_edition_jar() {
  local dir="$1" e j
  for e in aee ade aetl ee tl we e ie de; do
    j="$(find "$dir" -type f -iname "${e}_edition.jar" 2>/dev/null | head -1)"
    [[ -n "$j" ]] && { printf '%s' "$j"; return 0; }
  done
  j="$(find "$dir" -type f -iname '*edition*.jar' 2>/dev/null | head -1)"
  [[ -n "$j" ]] && { printf '%s' "$j"; return 0; }
  return 1
}
