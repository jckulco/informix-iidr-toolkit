#!/usr/bin/env bash
# =============================================================================
# check_ifx_prereqs.sh  —  AUTÓNOMO y de SOLO LECTURA
#
# Comprueba si un servidor con Informix 12.10 YA INSTALADO (p. ej. 12.10.FC14X2)
# cumple los prerrequisitos para actuar como SOURCE y/o TARGET de
# IBM InfoSphere Data Replication (CDC Replication Engine for Informix 11.4).
#
# No depende del resto del toolkit: copie solo este archivo al servidor.
# No modifica nada (solo consulta onstat/dbaccess y lee archivos de configuración).
#
# Uso (como root o como el usuario propietario de Informix):
#   sudo ./check_ifx_prereqs.sh [--role source|target|both] [--db BASE]... [opciones]
#
# Opciones:
#   --role R            source | target | both (defecto: both)
#   --db BASE           Base de datos a revisar (repetible o separadas por coma)
#   --cdc-user USUARIO  Usuario de base de datos que usará IIDR (defecto: usuario del motor)
#   --informixdir DIR   INFORMIXDIR (defecto: se autodetecta)
#   --server NOMBRE     INFORMIXSERVER / DBSERVERNAME (defecto: se autodetecta)
#   --onconfig ARCHIVO  Nombre del onconfig, p. ej. onconfig.ol_prod (defecto: se autodetecta)
#   --user USUARIO      Usuario del sistema operativo dueño del motor (defecto: se autodetecta)
#   --strict            Las advertencias (WARN) también producen código de salida 2
#   --no-color          Sin colores (se desactivan solos si la salida no es un terminal)
#   -h, --help          Esta ayuda
#
# Código de salida: 0 = apto · 1 = hay FAIL · 2 = solo WARN con --strict · 64 = error de uso/entorno
# =============================================================================
# shellcheck disable=SC2015  # emit() siempre devuelve 0: el patrón A && B || C es intencional
set -uo pipefail
umask 077

VERSION_CHECKER="1.0.8"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 64; }

ROLE=both; STRICT=no; NOCOLOR=no
IFXDIR="${INFORMIXDIR:-}"; SERVER="${INFORMIXSERVER:-}"; ONCFG="${ONCONFIG:-}"; IFX_USER=""; CDC_USER=""
DBS=()

while (( $# )); do
  case "$1" in
    --role)        [[ $# -ge 2 ]] || die "--role requiere un valor"; ROLE="$2"; shift 2 ;;
    --db)          [[ $# -ge 2 ]] || die "--db requiere un valor"
                   IFS=',' read -r -a _d <<<"$2"; DBS+=("${_d[@]}"); shift 2 ;;
    --cdc-user)    [[ $# -ge 2 ]] || die "--cdc-user requiere un valor"; CDC_USER="$2"; shift 2 ;;
    --informixdir) [[ $# -ge 2 ]] || die "--informixdir requiere un valor"; IFXDIR="$2"; shift 2 ;;
    --server)      [[ $# -ge 2 ]] || die "--server requiere un valor"; SERVER="$2"; shift 2 ;;
    --onconfig)    [[ $# -ge 2 ]] || die "--onconfig requiere un valor"; ONCFG="$2"; shift 2 ;;
    --user)        [[ $# -ge 2 ]] || die "--user requiere un valor"; IFX_USER="$2"; shift 2 ;;
    --strict)      STRICT=yes; shift ;;
    --no-color)    NOCOLOR=yes; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

case "$ROLE" in source|target|both) ;; *) die "--role debe ser source, target o both" ;; esac
for d in ${DBS[@]+"${DBS[@]}"}; do
  [[ "$d" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "Nombre de base no válido: '$d'"
done
for v in "$IFXDIR" "$SERVER" "$ONCFG" "$IFX_USER" "$CDC_USER"; do
  [[ -z "$v" || "$v" =~ ^[A-Za-z0-9_./-]+$ ]] || die "Valor no válido (solo letras, dígitos y _ . / -): '$v'"
done

if [[ -t 1 && "$NOCOLOR" == no ]]; then
  C_G=$'\033[0;32m'; C_Y=$'\033[0;33m'; C_R=$'\033[0;31m'; C_B=$'\033[0;36m'; C_BOLD=$'\033[1m'; C_X=$'\033[0m'
else C_G=""; C_Y=""; C_R=""; C_B=""; C_BOLD=""; C_X=""; fi

# ---------------------------------------------------------------- resultados --
declare -A CNT=( [S_PASS]=0 [S_WARN]=0 [S_FAIL]=0 [T_PASS]=0 [T_WARN]=0 [T_FAIL]=0 )
want_s() { [[ "$ROLE" == source || "$ROLE" == both ]]; }
want_t() { [[ "$ROLE" == target || "$ROLE" == both ]]; }
rank() { case "$1" in FAIL) echo 3 ;; WARN) echo 2 ;; PASS) echo 1 ;; *) echo 0 ;; esac; }

# emit ESTADO_SOURCE ESTADO_TARGET "mensaje" ["cómo corregirlo"]   (PASS|WARN|FAIL|INFO)
emit() {
  local ss="$1" st="$2" msg="$3" hint="${4:-}" show="INFO" tag col note=""
  want_s && [[ "$ss" != INFO ]] && CNT["S_$ss"]=$(( ${CNT["S_$ss"]} + 1 ))
  want_t && [[ "$st" != INFO ]] && CNT["T_$st"]=$(( ${CNT["T_$st"]} + 1 ))
  if   [[ "$ROLE" == source ]]; then show="$ss"
  elif [[ "$ROLE" == target ]]; then show="$st"
  else
    show="$ss"; (( $(rank "$st") > $(rank "$ss") )) && show="$st"
    [[ "$ss" != "$st" && "$ss" != INFO && "$st" != INFO ]] && note=" (source: $ss / target: $st)"
  fi
  case "$show" in PASS) col="$C_G" ;; WARN) col="$C_Y" ;; FAIL) col="$C_R" ;; *) col="$C_B" ;; esac
  printf '  %s[%s]%s %s%s\n' "$col" "$show" "$C_X" "$msg" "$note"
  if [[ "$show" == WARN || "$show" == FAIL ]] && [[ -n "$hint" ]]; then printf '         ↳ %s\n' "$hint"; fi
  return 0
}
both() { emit "$1" "$1" "${@:2}"; }                       # misma severidad en ambos roles
header() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$*" "$C_X"; }

# ----------------------------------------------------- detección de entorno --
proc_env() { tr '\0' '\n' < "/proc/$1/environ" 2>/dev/null | sed -n "s/^$2=//p" | head -1; }

detect_env() {
  local pid exe dir srv onc cand=() c
  while read -r pid; do
    [[ -n "$pid" ]] || continue
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
    [[ "$exe" == */bin/oninit ]] || continue
    dir="${exe%/bin/oninit}"; srv="$(proc_env "$pid" INFORMIXSERVER)"; onc="$(proc_env "$pid" ONCONFIG)"
    cand+=("$dir|$srv|$onc")
  done < <(pgrep -x oninit 2>/dev/null | sort -un)
  local uniq; mapfile -t uniq < <(printf '%s\n' ${cand[@]+"${cand[@]}"} | sort -u)

  if [[ -z "$IFXDIR" || -z "$SERVER" || -z "$ONCFG" ]]; then
    if (( ${#uniq[@]} == 1 )); then
      IFS='|' read -r dir srv onc <<<"${uniq[0]}"
      : "${IFXDIR:=$dir}"; : "${SERVER:=$srv}"; : "${ONCFG:=$onc}"
    elif (( ${#uniq[@]} > 1 )); then
      if [[ -n "$SERVER" ]]; then
        for c in "${uniq[@]}"; do
          IFS='|' read -r dir srv onc <<<"$c"
          if [[ "$srv" == "$SERVER" ]]; then : "${IFXDIR:=$dir}"; : "${ONCFG:=$onc}"; fi
        done
      else
        printf 'Se detectaron varias instancias de Informix en ejecución:\n' >&2
        printf '  %s\n' "${uniq[@]}" >&2
        die "Indique cuál revisar con --server NOMBRE"
      fi
    fi
  fi
  if [[ -z "$IFXDIR" && -r /etc/profile.d/informix.sh ]]; then
    IFXDIR="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\?INFORMIXDIR=//p' /etc/profile.d/informix.sh | head -1 | tr -d '"'"'"' ')"
  fi
  if [[ -z "$IFXDIR" ]]; then
    for c in /opt/informix /opt/IBM/informix /usr/informix /informix; do
      [[ -x "$c/bin/oninit" ]] && { IFXDIR="$c"; break; }
    done
  fi
  [[ -n "$IFXDIR" ]] || die "No se pudo detectar INFORMIXDIR. Use --informixdir DIR (o exporte INFORMIXDIR)."
  [[ -d "$IFXDIR" ]] || die "INFORMIXDIR no existe: $IFXDIR"
  IFXDIR="${IFXDIR%/}"

  if [[ -z "$SERVER" && -r /etc/profile.d/informix.sh ]]; then
    SERVER="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\?INFORMIXSERVER=//p' /etc/profile.d/informix.sh | head -1 | tr -d '"'"'"' ')"
  fi
  if [[ -z "$ONCFG" ]]; then
    local files=() f
    for f in "$IFXDIR"/etc/onconfig.*; do [[ -f "$f" && "$f" != *std ]] && files+=("$f"); done
    if [[ -n "$SERVER" && -f "$IFXDIR/etc/onconfig.$SERVER" ]]; then ONCFG="onconfig.$SERVER"
    elif (( ${#files[@]} == 1 )); then ONCFG="$(basename "${files[0]}")"
    fi
  fi
  [[ -n "$SERVER" ]] || die "No se pudo detectar INFORMIXSERVER. Use --server NOMBRE."
  [[ -n "$ONCFG"  ]] || die "No se pudo detectar el onconfig. Use --onconfig onconfig.NOMBRE."
  ONCFG_PATH="$IFXDIR/etc/$ONCFG"

  if [[ -z "$IFX_USER" ]]; then
    [[ -f "$ONCFG_PATH" ]] && IFX_USER="$(stat -c '%U' "$ONCFG_PATH" 2>/dev/null || true)"
    if [[ -z "$IFX_USER" || "$IFX_USER" == root ]]; then
      id informix >/dev/null 2>&1 && IFX_USER=informix || IFX_USER="$(id -un)"
    fi
  fi
  id "$IFX_USER" >/dev/null 2>&1 || die "El usuario '$IFX_USER' no existe (use --user)."
  : "${CDC_USER:=$IFX_USER}"
  SQLHOSTS="${INFORMIXSQLHOSTS:-$IFXDIR/etc/sqlhosts}"
}

# Ejecuta una orden como el usuario del motor, con su entorno de Informix.
as_ifx() {
  local envs full
  envs="export INFORMIXDIR=$(printf %q "$IFXDIR") INFORMIXSERVER=$(printf %q "$SERVER") ONCONFIG=$(printf %q "$ONCFG");"
  [[ -z "${INFORMIXSQLHOSTS:-}" ]] || envs+=" export INFORMIXSQLHOSTS=$(printf %q "$INFORMIXSQLHOSTS");"
  envs+=' export PATH="$INFORMIXDIR/bin:$PATH" LD_LIBRARY_PATH="$INFORMIXDIR/lib:$INFORMIXDIR/lib/esql${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; cd /tmp;'
  full="$envs $1"
  local t=(); command -v timeout >/dev/null 2>&1 && t=(timeout 90)
  if [[ "$(id -un)" == "$IFX_USER" ]]; then "${t[@]}" bash -c "$full"
  elif [[ $EUID -eq 0 ]]; then "${t[@]}" su -s /bin/bash "$IFX_USER" -c "$full"
  else return 126; fi
}

# q BASE "SELECT ..." → filas (sin el '|' final) por stdout; devuelve !=0 si dbaccess falla.
Q_ERR=""
q() {
  local db="$1" sql="$2" out="$WORK/out.$$.$RANDOM" f="$WORK/q.sql" res rc
  printf "UNLOAD TO '%s' DELIMITER '|' %s;\n" "$out" "$sql" > "$f"; chmod 644 "$f"
  : > "$out"; chmod 666 "$out"
  res="$(as_ifx "dbaccess $(printf %q "$db") $(printf %q "$f") 2>&1")"; rc=$?
  if (( rc != 0 )); then Q_ERR="$(tr '\n' ' ' <<<"$res" | tr -s ' ' | cut -c1-200)"; rm -f "$out"; return 1; fi
  sed 's/|$//' "$out"; rm -f "$out"; return 0
}
q1() { local r; r="$(q "$@")" || return 1; printf '%s' "${r%%$'\n'*}"; }   # primera fila
int_norm() { local v="${1%%$'\n'*}"; v="${v%%|*}"; v="${v//[[:space:]]/}"; v="${v%%.*}"; [[ "$v" =~ ^[0-9]+$ ]] && printf '%s' "$v"; return 0; }

onc_get() {  # valor de un parámetro del onconfig (sin comentarios); vacío si no existe
  [[ -r "$ONCFG_PATH" ]] || return 0
  awk -v p="$1" '$1 == p { if (NF > 1 && $2 !~ /^#/) { sub(/^[^[:space:]]+[[:space:]]+/, ""); sub(/[[:space:]]*#.*$/, ""); sub(/[[:space:]]+$/, ""); print }; exit }' "$ONCFG_PATH"
}

# ------------------------------------------------------------------ chequeos --
check_install() {
  header "1. Instalación y motor"
  if [[ -x "$IFXDIR/bin/oninit" ]]; then both PASS "Informix en $IFXDIR (servidor '$SERVER', onconfig '$ONCFG', usuario '$IFX_USER')"
  else both FAIL "No existe $IFXDIR/bin/oninit" "Verifique --informixdir"; return; fi

  local out; out="$(as_ifx 'onstat -V 2>&1' | head -3)"
  VER="$(grep -oE '[0-9]+\.[0-9]+\.[A-Z]{2}[0-9]+[A-Z0-9]*' <<<"$out" | head -1)"
  if [[ -n "$VER" ]]; then
    local suf=""
    [[ "$VER" =~ ^[0-9]+\.[0-9]+\.[A-Z]{2}[0-9]+(W[0-9]+)?(X[0-9]+)?([A-Z]*)$ ]] && suf="${BASH_REMATCH[3]}"
    both PASS "Versión de Informix: $VER"
    if [[ "$VER" == 12.10.* ]]; then both INFO "Versión 12.10 (la soportada por IIDR 11.4 para este escenario)"
    else both WARN "La versión no es 12.10: confirme en la matriz de compatibilidad de IIDR 11.4"; fi
    case "$suf" in
      DE|IE|WE|EE|AEE|ADE|E) both INFO "Sufijo de edición '$suf'. Confirme que su licencia incluye CDC/IIDR (Developer/Innovator-C/Express suelen NO cubrir producción)." ;;
      "") both INFO "Build sin sufijo de edición: lo habitual en Enterprise. Confirme con su contrato que cubre CDC/IIDR." ;;
      *)  both WARN "Sufijo de edición no catalogado '$suf'. Confirme que su licencia cubre CDC/IIDR." ;;
    esac
  else
    both WARN "No se pudo determinar la versión con 'onstat -V'" "Ejecute 'onstat -V' como $IFX_USER y revise el entorno"
  fi

  local perm own grp
  perm="$(stat -c '%a' "$IFXDIR/bin/oninit")"; own="$(stat -c '%U:%G' "$IFXDIR/bin/oninit")"
  grp="$(stat -c '%G' "$IFXDIR/bin/oninit")"
  if [[ "$perm" == "6755" && "$own" == root:* ]]; then both PASS "oninit setuid root ($own, $perm)"
  else both FAIL "oninit con $own modo $perm (debe ser root:<grupo informix> 6755)" "chown root:$grp $IFXDIR/bin/oninit && chmod 6755 $IFXDIR/bin/oninit"; fi

  local rc=0 st; st="$(as_ifx 'onstat - 2>&1')" || rc=$?
  if (( rc == 126 )); then
    both FAIL "Este script debe ejecutarse como root o como '$IFX_USER' para consultar el motor" "Ejecute: sudo $0 ..."
    ENGINE_UP=no
  elif (( rc == 5 )) || grep -q 'On-Line' <<<"$st"; then both PASS "Motor On-Line"; ENGINE_UP=yes
  else both FAIL "El motor NO está On-Line (onstat - devolvió $rc)" "Inícielo con 'oninit' como $IFX_USER y revise online.log"; ENGINE_UP=no; fi

  local mode; mode="$(stat -c '%a' "$ONCFG_PATH" 2>/dev/null || true)"
  if [[ ! -f "$ONCFG_PATH" ]]; then both FAIL "No existe el onconfig $ONCFG_PATH" "Verifique --onconfig"
  elif [[ "$mode" == "600" || "$mode" =~ [2367]$ ]]; then both WARN "Permisos del onconfig $mode (Informix rechaza 600 y o+w)" "chmod 660 $ONCFG_PATH"
  else both PASS "onconfig legible: $ONCFG_PATH (modo $mode)"; fi
}

# Direcciones en escucha para un puerto TCP leyendo /proc/net/tcp y tcp6 (IPv4: a.b.c.d; IPv6: [::] / [::1])
proc_listen() {
  local port="$1" hexp; hexp="$(printf '%04X' "$port")"
  PORT_DEC="$port" awk -v hp="$hexp" '
    function h(x) { return index("0123456789ABCDEF", toupper(substr(x,1,1))) * 16 - 16 + index("0123456789ABCDEF", toupper(substr(x,2,1))) - 1 }
    FNR > 1 && $4 == "0A" {
      n = split($2, a, ":"); if (a[n] != hp) next
      ip = a[1]
      if (length(ip) == 8) printf "%d.%d.%d.%d:%s\n", h(substr(ip,7,2)), h(substr(ip,5,2)), h(substr(ip,3,2)), h(substr(ip,1,2)), ENVIRON["PORT_DEC"]
      else if (ip ~ /^0+$/) printf "[::]:%s\n", ENVIRON["PORT_DEC"]
      else if (ip == "00000000000000000000000001000000") printf "[::1]:%s\n", ENVIRON["PORT_DEC"]
      else printf "[%s]:%s\n", ip, ENVIRON["PORT_DEC"]
    }' /proc/net/tcp /proc/net/tcp6 2>/dev/null
}

check_network() {
  header "2. Red (sqlhosts / puerto)"
  if [[ ! -r "$SQLHOSTS" ]]; then both FAIL "No se puede leer sqlhosts: $SQLHOSTS" "Verifique INFORMIXSQLHOSTS o permisos"; return; fi
  local line proto host svc port
  line="$(awk -v s="$SERVER" '!/^[[:space:]]*#/ && $1 == s { print $2, $3, $4; exit }' "$SQLHOSTS")"
  if [[ -z "$line" ]]; then both FAIL "sqlhosts no tiene entrada para '$SERVER'" "Agregue: $SERVER onsoctcp <host> <puerto>"; return; fi
  read -r proto host svc <<<"$line"
  if [[ "$proto" =~ ^on(soc|tli)tcp$|^onsocssl$ ]]; then both PASS "sqlhosts: $SERVER $proto $host $svc"
  else both FAIL "Protocolo '$proto' no es TCP: IIDR se conecta por JDBC/TCP" "Use onsoctcp en la entrada de $SERVER (o defina un alias TCP en DBSERVERALIASES)"; return; fi

  port="$svc"
  if [[ ! "$port" =~ ^[0-9]+$ ]]; then port="$(getent services "$svc/tcp" 2>/dev/null | awk '{split($2,a,"/"); print a[1]}')"; fi
  if [[ ! "$port" =~ ^[0-9]+$ ]]; then both FAIL "No se pudo resolver el servicio '$svc' a un puerto (/etc/services)"; return; fi
  both INFO "Puerto TCP efectivo: $port"

  local listing="" have_tool=yes
  if command -v ss >/dev/null 2>&1; then listing="$(ss -Hltn 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {print $4}')"
  elif command -v netstat >/dev/null 2>&1; then listing="$(netstat -ltn 2>/dev/null | awk -v p=":$port" '$4 ~ p"$" {print $4}')"
  elif [[ -r /proc/net/tcp ]]; then listing="$(proc_listen "$port")"   # sin ss/netstat: se lee /proc/net/tcp{,6}
  else have_tool=no; both WARN "No hay 'ss', 'netstat' ni /proc/net/tcp: no se pudo comprobar el puerto"; fi
  if [[ -n "$listing" ]]; then
    both PASS "Puerto $port en escucha ($(tr '\n' ' ' <<<"$listing" | sed 's/ $//'))"
    if grep -qE '^(0\.0\.0\.0|\*|\[::\]):' <<<"$listing"; then :
    elif ! grep -qvE '^(127\.|\[::1\])' <<<"$listing"; then
      both WARN "Escucha solo en loopback: un Replication Engine/Access Server en otro host no podrá conectar" "Ponga la IP/hostname real del servidor en sqlhosts y reinicie el motor"
    fi
  elif [[ "$have_tool" == yes ]]; then
    both FAIL "Nadie escucha en el puerto $port" "Verifique sqlhosts/NETTYPE y que el listener TCP esté activo"
  fi

  if systemctl is-active --quiet firewalld 2>/dev/null; then
    if firewall-cmd --query-port="$port/tcp" >/dev/null 2>&1; then both PASS "firewalld permite $port/tcp"
    else both WARN "firewalld activo y $port/tcp no está abierto (clientes remotos no conectarán)" "firewall-cmd --permanent --add-port=$port/tcp && firewall-cmd --reload"; fi
  fi
  if getent hosts "$(hostname)" >/dev/null 2>&1; then both PASS "El hostname '$(hostname)' se resuelve"
  else both WARN "El hostname '$(hostname)' no se resuelve (agréguelo a /etc/hosts o DNS)"; fi
}

check_onconfig() {
  header "3. Configuración del motor (onconfig)"
  [[ -r "$ONCFG_PATH" ]] || { both FAIL "onconfig ilegible"; return; }
  local v

  v="$(onc_get DBSERVERNAME)"
  [[ "$v" == "$SERVER" ]] && both PASS "DBSERVERNAME=$v" || both WARN "DBSERVERNAME='$v' difiere de INFORMIXSERVER='$SERVER'"

  # Espacios: sbspace (CDC) y dbspace temporal
  SPACES_OK=no; local sp=""
  if [[ "${ENGINE_UP:-no}" == yes ]]; then
    sp="$(q sysmaster "SELECT name, is_sbspace, is_temp FROM sysdbspaces")" && SPACES_OK=yes || both WARN "No se pudo consultar sysdbspaces: $Q_ERR"
  fi
  local sb; sb="$(onc_get SBSPACENAME)"
  if [[ -z "$sb" ]]; then
    emit FAIL WARN "SBSPACENAME vacío (CDC usa un sbspace)" "onspaces -c -S sbspace1 -p <ruta> -o 0 -s <KB> y luego: onmode -wf SBSPACENAME=sbspace1"
  elif [[ "$SPACES_OK" == yes ]]; then
    if grep -qE "^${sb}[|]1[|]" <<<"$sp"; then both PASS "SBSPACENAME=$sb (existe y es sbspace)"
    else emit FAIL WARN "SBSPACENAME=$sb pero ese espacio no existe o no es un sbspace" "Cree el sbspace: onspaces -c -S $sb -p <ruta> -o 0 -s <KB>"; fi
  else both INFO "SBSPACENAME=$sb (no verificado: motor no disponible)"; fi

  local tmp; tmp="$(onc_get DBSPACETEMP)"
  if [[ -z "$tmp" ]]; then both WARN "DBSPACETEMP vacío (los temporales caen en rootdbs)" "Cree un dbspace temporal (onspaces -c -d tempdbs1 -t ...) y: onmode -wf DBSPACETEMP=tempdbs1"
  elif [[ "$SPACES_OK" == yes ]]; then
    local t miss=""
    IFS=':,' read -r -a _t <<<"$tmp"
    for t in "${_t[@]}"; do grep -qE "^${t}[|][01][|]1\$" <<<"$sp" || miss+="$t "; done
    [[ -z "$miss" ]] && both PASS "DBSPACETEMP=$tmp (dbspaces temporales existentes)" || both WARN "DBSPACETEMP=$tmp: no son dbspaces temporales válidos: $miss"
  fi

  local lf ls; lf="$(int_norm "$(onc_get LOGFILES)")"; ls="$(int_norm "$(onc_get LOGSIZE)")"
  if [[ -n "$lf" && -n "$ls" ]]; then
    local mb=$(( lf * ls / 1024 ))
    if (( mb >= 64 )); then both PASS "Logical logs: $lf × ${ls} KB = ${mb} MB"
    else emit WARN INFO "Logical logs pequeños: $lf × ${ls} KB = ${mb} MB (en source, IIDR lee de ellos; se recomiendan ≥ 64 MB)" "Agregue logical logs: onparams -a -d <dbspace> -s <KB>"; fi
  else both WARN "No se pudo leer LOGFILES/LOGSIZE del onconfig"; fi

  v="$(onc_get DYNAMIC_LOGS)"
  [[ "$v" == "2" ]] && both PASS "DYNAMIC_LOGS=2" || emit WARN INFO "DYNAMIC_LOGS=${v:-<sin valor>} (se recomienda 2 en source para cargas grandes)" "onmode -wf DYNAMIC_LOGS=2"

  local lt alarm bk=no; lt="$(onc_get LTAPEDEV)"; alarm="$(onc_get ALARMPROGRAM)"
  [[ -n "$alarm" && "$alarm" != /* ]] && alarm="$IFXDIR/etc/$alarm"
  if [[ -n "$alarm" && -r "$alarm" ]] && grep -qE '^[[:space:]]*BACKUPLOGS=Y' "$alarm"; then bk=yes; fi
  if [[ -n "$lt" && "$lt" != /dev/null ]] && [[ "$bk" == yes ]]; then
    emit PASS INFO "Respaldo de logical logs configurado (LTAPEDEV=$lt, BACKUPLOGS=Y)"
  elif [[ "$(onc_get BAR_ACT_LOG)" != "" ]] && command -v onbar >/dev/null 2>&1; then
    emit PASS INFO "ON-Bar presente: verifique que respalde los logical logs"
  else
    emit WARN INFO "Sin respaldo automático de logical logs (LTAPEDEV='${lt:-<vacío>}', BACKUPLOGS=${bk})" "Configure LTAPEDEV y ALARMPROGRAM con BACKUPLOGS=Y, o use ON-Bar; si no, los logs se llenan y bloquean el motor"
  fi
}

check_cdc_api() {
  header "4. API de Change Data Capture (syscdcv1)"
  [[ "${ENGINE_UP:-no}" == yes ]] || { both FAIL "Sin motor en línea no se puede revisar syscdcv1"; return; }
  local r; r="$(q1 sysmaster "SELECT name FROM sysdatabases WHERE name = 'syscdcv1'")" || { both FAIL "Consulta fallida: $Q_ERR"; return; }
  if [[ -z "$r" ]]; then
    emit FAIL WARN "La base syscdcv1 no existe" "Créela con \$INFORMIXDIR/etc/syscdcv1.sql: dbaccess - \$INFORMIXDIR/etc/syscdcv1.sql (como $IFX_USER). En target se recomienda tenerla."
    return
  fi
  both PASS "Base syscdcv1 existe"
  local n; n="$(int_norm "$(q1 syscdcv1 "SELECT COUNT(*) FROM sysprocedures WHERE procname LIKE 'cdc%'" || true)")"
  if [[ -n "$n" ]] && (( n > 0 )); then both PASS "syscdcv1 expone $n rutinas cdc*"
  else emit FAIL WARN "syscdcv1 existe pero no contiene rutinas cdc* (instalación incompleta)" "Vuelva a ejecutar syscdcv1.sql"; fi
}

check_database() {  # check_database NOMBRE
  local db="$1" row logging ansi
  header "5. Base de datos: $db"
  [[ "${ENGINE_UP:-no}" == yes ]] || { both FAIL "Sin motor en línea"; return; }
  row="$(q1 sysmaster "SELECT is_logging, is_buff_log, is_ansi FROM sysdatabases WHERE name = '$db'")" || { both FAIL "Consulta fallida: $Q_ERR"; return; }
  if [[ -z "$row" ]]; then both FAIL "La base '$db' no existe"; return; fi
  both PASS "Base '$db' existe"
  logging="${row%%|*}"; ansi="${row##*|}"
  if [[ "$logging" == "1" ]]; then both PASS "Logging de transacciones activo (is_logging|is_buff_log|is_ansi = $row)"
  else both FAIL "La base '$db' NO tiene logging (requisito de IIDR en source y target)" "Active el logging: ontape -s -B $db (o ondblog/onbar) y haga un archive nivel 0"; fi
  [[ "$ansi" == "1" ]] && both INFO "Base ANSI (MODE ANSI): revise la compatibilidad de su aplicación con IIDR"

  local ut; ut="$(q1 "$db" "SELECT usertype FROM sysusers WHERE username = '$CDC_USER'" || true)"
  if [[ "$ut" == "D" ]]; then both PASS "Usuario '$CDC_USER' tiene DBA en '$db'"
  elif [[ -z "$ut" && "$CDC_USER" == "$IFX_USER" ]]; then both PASS "Usuario '$CDC_USER' es el propietario/DBSA del motor"
  else both FAIL "Usuario '$CDC_USER' sin DBA en '$db' (tipo: ${ut:-ninguno})" "GRANT DBA TO $CDC_USER;  (conectado a $db)"; fi

  local tabs; tabs="$(q "$db" "SELECT t.tabname FROM systables t WHERE t.tabid >= 100 AND t.tabtype = 'T' AND t.tabname[1,3] <> 'ts_' AND NOT EXISTS (SELECT 1 FROM sysconstraints c WHERE c.tabid = t.tabid AND c.constrtype = 'P')" || true)"
  if [[ -z "$tabs" ]]; then both PASS "Todas las tablas de usuario tienen PRIMARY KEY (se excluyen las ts_* de IIDR)"
  else both WARN "Tablas sin PRIMARY KEY (IIDR las replica con peor rendimiento y riesgo de duplicados): $(tr '\n' ' ' <<<"$tabs" | cut -c1-300)" "ALTER TABLE <t> ADD CONSTRAINT PRIMARY KEY (<col>) — o defina una clave de replicación en la suscripción"; fi

  local blobs; blobs="$(int_norm "$(q1 "$db" "SELECT COUNT(*) FROM syscolumns c, systables t WHERE c.tabid = t.tabid AND t.tabid >= 100 AND t.tabtype = 'T' AND MOD(c.coltype, 256) IN (11, 12)" || true)")"
  [[ -n "$blobs" ]] && (( blobs > 0 )) && both INFO "$blobs columna(s) BYTE/TEXT: verifique su soporte en la documentación de IIDR 11.4 para Informix"
  return 0
}

check_os() {
  header "6. Sistema operativo"
  local grp; grp="$(stat -c '%G' "$IFXDIR/bin/oninit" 2>/dev/null || echo informix)"
  if id -nG "$IFX_USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$grp"; then both PASS "Usuario '$IFX_USER' pertenece al grupo '$grp'"
  else both WARN "Usuario '$IFX_USER' no pertenece al grupo '$grp'"; fi

  if [[ "$CDC_USER" != "$IFX_USER" ]]; then
    id "$CDC_USER" >/dev/null 2>&1 && both PASS "Usuario '$CDC_USER' existe en el SO (autenticación del motor)" \
      || both WARN "Usuario '$CDC_USER' no existe en el SO: Informix autentica contra el SO, IIDR no podrá conectar" "useradd $CDC_USER y asigne contraseña"
  fi

  local jar; jar="$(ls "$IFXDIR"/jdbc/lib/ifxjdbc.jar 2>/dev/null | head -1)"
  [[ -n "$jar" ]] && both INFO "Driver JDBC de Informix presente: $jar" || both INFO "No se encontró $IFXDIR/jdbc/lib/ifxjdbc.jar (IIDR trae su propio driver; no es bloqueante)"

  local fm; fm="$(df -Pm "$IFXDIR" 2>/dev/null | awk 'NR==2 {print $4}')"
  [[ "$fm" =~ ^[0-9]+$ ]] && { (( fm >= 1024 )) && both PASS "Espacio libre en el filesystem de INFORMIXDIR: ${fm} MB" || both WARN "Poco espacio libre en INFORMIXDIR: ${fm} MB"; }
  return 0
}

# --------------------------------------------------------------------- main --
detect_env
WORK="$(mktemp -d /tmp/ifxprereq.XXXXXX)" || die "No se pudo crear el directorio temporal"
chmod 777 "$WORK"
trap 'rm -rf "$WORK"' EXIT

printf '%sVerificación de prerrequisitos IIDR 11.4 para Informix%s  (check_ifx_prereqs %s)\n' "$C_BOLD" "$C_X" "$VERSION_CHECKER"
printf 'Host: %s · Fecha: %s · Rol evaluado: %s\n' "$(hostname)" "$(date '+%F %T')" "$ROLE"
printf 'Modo: SOLO LECTURA (no se modifica nada)\n'

VER=""; ENGINE_UP=no; SPACES_OK=no
check_install
check_network
check_onconfig
check_cdc_api
if (( ${#DBS[@]} )); then
  for d in "${DBS[@]}"; do check_database "$d"; done
else
  header "5. Bases de datos"
  if [[ "$ENGINE_UP" == yes ]]; then
    ul="$(q sysmaster "SELECT name FROM sysdatabases WHERE name NOT IN ('sysmaster','sysutils','sysuser','sysadmin','sysha','syscdcv1','sysmaster')" 2>/dev/null | tr '\n' ' ')"
    both INFO "No se indicó --db. Bases de usuario encontradas: ${ul:-<ninguna>}"
    both INFO "Revise cada una con: $0 --db NOMBRE"
  else both INFO "No se indicó --db (y el motor no está disponible para listar bases)"; fi
fi
check_os

# ----------------------------------------------------------------- veredicto --
verdict() {  # verdict S|T
  local p=${CNT[$1_PASS]} w=${CNT[$1_WARN]} f=${CNT[$1_FAIL]} txt col
  if   (( f > 0 )); then txt="NO APTO"; col="$C_R"
  elif (( w > 0 )); then txt="APTO CON ADVERTENCIAS"; col="$C_Y"
  else txt="APTO"; col="$C_G"; fi
  printf '  %-7s %s%s%s   (PASS: %s · WARN: %s · FAIL: %s)\n' "$2" "$col" "$txt" "$C_X" "$p" "$w" "$f"
}
header "Resultado"
want_s && verdict S SOURCE
want_t && verdict T TARGET

FAILS=0; WARNS=0
want_s && { FAILS=$((FAILS + CNT[S_FAIL])); WARNS=$((WARNS + CNT[S_WARN])); }
want_t && { FAILS=$((FAILS + CNT[T_FAIL])); WARNS=$((WARNS + CNT[T_WARN])); }
printf '\n  Nota: lo marcado como recomendación (WARN) no impide replicar, pero conviene corregirlo.\n'
printf '  Este script solo lee; las correcciones sugeridas (↳) debe aplicarlas usted.\n'
if (( FAILS > 0 )); then exit 1
elif (( WARNS > 0 )) && [[ "$STRICT" == yes ]]; then exit 2
fi
exit 0
