#!/usr/bin/env bash
# =============================================================================
# iidr_chcclp_demo.sh
#
# Crea y opera una suscripción de prueba source -> target en IIDR 11.4 SOLO con
# línea de comandos (CHCCLP), sin Management Console ni Windows. Pensado para el
# laboratorio donde Informix, el Replication Engine (2 instancias creadas con
# dmconfigurets) y el Access Server corren en el mismo servidor.
#
# Requisitos previos (no los hace este script, salvo `user`):
#   * Informix configurado con el toolkit (bases source/target, syscdcv1).
#   * Dos instancias del Replication Engine for Informix en ejecución
#     (dmconfigurets): una para la BD source y otra para la target.
#   * Access Server instalado y en ejecución (bin/dmaccessserver).
#
# Uso:
#   sudo ./scripts/iidr_chcclp_demo.sh COMANDO [opciones]
#
# Comandos:
#   user      Crea el usuario del Access Server (dmcreateuser) con rol SYSADMIN
#   setup     Registra datastores y conexiones, crea la suscripción y mapea las tablas demo
#   refresh   Marca las tablas para refresh y lo ejecuta (carga inicial)
#   start     Inicia el mirroring continuo
#   status    Muestra mapeos, estado de replicación y actividad
#   all       setup + refresh + start + status
#
# Opciones:
#   --config ARCHIVO     Archivo de configuración del toolkit
#   --as-dir DIR         Instalación del Access Server
#                        (defecto: /opt/IBM/InfoSphereDataReplication/AccessServer)
#   --as-host HOST       Host del Access Server (defecto: localhost)
#   --as-port PUERTO     Puerto del Access Server (defecto: 10101)
#   --as-user USUARIO    Usuario del Access Server (defecto: admin2)
#   --src-ds NOMBRE      Datastore source (defecto: ifx_source)   --src-port PUERTO (defecto: 11001)
#   --tgt-ds NOMBRE      Datastore target (defecto: ifx_target)   --tgt-port PUERTO (defecto: 11002)
#   --ds-host HOST       Host de las instancias del engine (defecto: localhost)
#   --sub NOMBRE         Nombre de la suscripción (defecto: SUB_DEMO)
#   -h, --help           Esta ayuda
#
# Contraseña del Access Server: variable IIDR_AS_PASS o se pregunta sin eco.
#   Política de IIDR: mínimo 6 caracteres, 2 letras y 2 caracteres no alfabéticos.
# La contraseña de base de datos se toma del archivo de credenciales del toolkit.
# Los scripts CHCCLP se generan en un directorio temporal (modo 700) y se borran al terminar.
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

CMD="${1:-}"; [[ -n "$CMD" ]] || { usage; exit 1; }
[[ "$CMD" == "-h" || "$CMD" == "--help" ]] && { usage; exit 0; }
shift

AS_DIR="/opt/IBM/InfoSphereDataReplication/AccessServer"
AS_HOST="localhost"; AS_PORT="10101"; AS_USER="admin2"
SRC_DS="ifx_source"; SRC_PORT="11001"; TGT_DS="ifx_target"; TGT_PORT="11002"
DS_HOST="localhost"; SUB="SUB_DEMO"
DEMO_TABLES=(clientes pedidos)

while (( $# )); do
  case "$1" in
    --config)   [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --as-dir)   [[ $# -ge 2 ]] || die "--as-dir requiere un valor"; AS_DIR="$2"; shift 2 ;;
    --as-host)  [[ $# -ge 2 ]] || die "--as-host requiere un valor"; AS_HOST="$2"; shift 2 ;;
    --as-port)  [[ $# -ge 2 ]] || die "--as-port requiere un valor"; AS_PORT="$2"; shift 2 ;;
    --as-user)  [[ $# -ge 2 ]] || die "--as-user requiere un valor"; AS_USER="$2"; shift 2 ;;
    --src-ds)   [[ $# -ge 2 ]] || die "--src-ds requiere un valor"; SRC_DS="$2"; shift 2 ;;
    --src-port) [[ $# -ge 2 ]] || die "--src-port requiere un valor"; SRC_PORT="$2"; shift 2 ;;
    --tgt-ds)   [[ $# -ge 2 ]] || die "--tgt-ds requiere un valor"; TGT_DS="$2"; shift 2 ;;
    --tgt-port) [[ $# -ge 2 ]] || die "--tgt-port requiere un valor"; TGT_PORT="$2"; shift 2 ;;
    --ds-host)  [[ $# -ge 2 ]] || die "--ds-host requiere un valor"; DS_HOST="$2"; shift 2 ;;
    --sub)      [[ $# -ge 2 ]] || die "--sub requiere un valor"; SUB="$2"; shift 2 ;;
    -h|--help)  usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

case "$CMD" in user|setup|refresh|start|status|all) ;; *) die "Comando desconocido: $CMD (use --help)" ;; esac

load_config
validate_config
require_root

# --- validación de entradas (se interpolan en scripts CHCCLP) -------------------------------------
valid_name() { [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_]{0,63}$ ]]; }
valid_name "$AS_USER" || die "--as-user inválido (letras, números y _)."
valid_name "$SRC_DS"  || die "--src-ds inválido."
valid_name "$TGT_DS"  || die "--tgt-ds inválido."
valid_name "$SUB"     || die "--sub inválido."
valid_port "$AS_PORT"  || die "--as-port inválido."
valid_port "$SRC_PORT" || die "--src-port inválido."
valid_port "$TGT_PORT" || die "--tgt-port inválido."
valid_addr "$AS_HOST"  || die "--as-host inválido."
valid_addr "$DS_HOST"  || die "--ds-host inválido."
valid_path "$AS_DIR"   || die "--as-dir inválido (ruta absoluta sin caracteres especiales)."
[[ "$SRC_DS" != "$TGT_DS" ]] || die "Los datastores source y target deben tener nombres distintos."

CHCCLP="$AS_DIR/bin/chcclp"
DMCREATEUSER="$AS_DIR/bin/dmcreateuser"
[[ -x "$CHCCLP" ]] || die "No se encontró $CHCCLP. ¿Está instalado el Access Server? (use --as-dir)"

# El Access Server suele instalarse con un usuario normal: se ejecuta como su propietario.
OWNER="$(stat -c %U "$CHCCLP")"
# Se ejecuta desde el directorio del Access Server: el directorio actual (p. ej. un clon de git de root, modo 700)
# puede no ser accesible para el propietario del Access Server y los lanzadores de IIDR lo necesitan.
as_owner() {  # as_owner COMANDO ARG...   (los argumentos se pasan sin pasar por el shell del usuario)
  if [[ "$OWNER" == "root" ]]; then ( cd "$AS_DIR/bin" && "$@" )
  else
    # El comando viaja como UNA sola cadena (-c) con cada argumento escapado: si se pasaran como argumentos de su,
    # opciones como "-f" las interpretaría su (--fast) en lugar del programa.
    local cmdline; cmdline="cd $(printf '%q' "$AS_DIR/bin") && exec $(printf '%q ' "$@")"
    su -s /bin/bash "$OWNER" -c "$cmdline"
  fi
}

# --- contraseñas -------------------------------------------------------------------------------------------
valid_as_password() {  # política de IIDR: >= 6 caracteres, >= 2 letras, >= 2 no alfabéticos
  local p="$1" letters nonalpha
  letters="$(tr -cd '[:alpha:]' <<<"$p")"; nonalpha="$(tr -d '[:alpha:]' <<<"$p")"
  [[ ${#p} -ge 6 && ${#letters} -ge 2 && ${#nonalpha} -ge 2 ]] || return 1
  [[ "$p" =~ ^[A-Za-z0-9_.@+-]+$ ]]   # sin comillas ni ';' que rompan la sintaxis de CHCCLP
}
AS_PASS="${IIDR_AS_PASS:-}"
if [[ -z "$AS_PASS" ]]; then
  [[ -t 0 ]] || die "Defina IIDR_AS_PASS (no hay terminal para preguntarla)."
  read -r -s -p "Contraseña del usuario '$AS_USER' del Access Server: " AS_PASS; echo
fi
valid_as_password "$AS_PASS" || die "Contraseña no válida: mínimo 6 caracteres, 2 letras y 2 no alfabéticos; solo A-Z a-z 0-9 _ . @ + -"

if [[ "$CDC_USER" == "$IFX_USER" ]]; then DB_PASS="$(_cred_get IFX_PASS)"; else DB_PASS="$(_cred_get CDC_PASS)"; fi
[[ -n "$DB_PASS" ]] || die "No hay contraseña de base de datos en $CREDENTIALS_FILE."
[[ "$DB_PASS" =~ ^[A-Za-z0-9_.@+-]+$ ]] || die "La contraseña de base de datos contiene caracteres que CHCCLP no admite sin comillas."

# --- ejecución de CHCCLP --------------------------------------------------------------------------------------
TMPD="$(mktemp -d /var/tmp/ifxchcclp.XXXXXX)"
register_cleanup "$TMPD"
chown "$OWNER" "$TMPD"; chmod 700 "$TMPD"

run_chcclp() {  # run_chcclp SALIDA < cuerpo   -> guarda la salida (sin contraseñas) y devuelve 1 si hay [ERR
  local out="$1" f="$TMPD/s.$RANDOM.chcclp" rc=0
  {
    echo "chcclp session set to cdc;"
    echo "connect server hostname $AS_HOST port $AS_PORT username $AS_USER password $AS_PASS;"
    cat
    echo "disconnect server;"
  } > "$f"
  chown "$OWNER" "$f"; chmod 600 "$f"
  as_owner "$CHCCLP" -f "$f" > "$out" 2>&1 || rc=$?
  rm -f "$f"
  grep -qE '\[ERR[0-9]+\]' "$out" && rc=1
  # CHCCLP imprime su ayuda de uso (sin ejecutar nada) cuando no puede leer el script o los argumentos
  if grep -q 'Starts the command line processor' "$out"; then
    echo "[ERR] CHCCLP no ejecutó el script (mostró su ayuda de uso). Revise permisos de $TMPD y de $AS_DIR/bin." >> "$out"; rc=1
  fi
  return "$rc"
}
show_out() { grep -vE 'password|^$' "$1" | sed 's/^/    /'; }

ctx() { printf 'connect datastore name %s context source;\nconnect datastore name %s context target;\nselect subscription name %s;\n' "$SRC_DS" "$TGT_DS" "$SUB"; }

# --- comandos -----------------------------------------------------------------------------------------------------
cmd_user() {
  header "Usuario del Access Server: $AS_USER"
  [[ -x "$DMCREATEUSER" ]] || die "No se encontró $DMCREATEUSER."
  if as_owner "$DMCREATEUSER" "$AS_USER" "$AS_USER" "$AS_USER" "$AS_PASS" SYSADMIN TRUE FALSE TRUE; then
    ok "Usuario '$AS_USER' creado (rol SYSADMIN). Verifique que el Access Server esté en ejecución."
  else
    warn "dmcreateuser falló (¿el usuario ya existe?). Si existe, use --as-user con otro nombre."
    return 1
  fi
}

cmd_setup() {
  header "Datastores, conexiones, suscripción y mapeos"
  local out="$TMPD/o.setup" probe="$TMPD/o.probe" sch="$IFX_USER" t

  run_chcclp "$out" <<< "list access datastores;" || { show_out "$out"; die "No se pudo conectar al Access Server en $AS_HOST:$AS_PORT con '$AS_USER'."; }
  for pair in "$SRC_DS:$SRC_PORT" "$TGT_DS:$TGT_PORT"; do
    local ds="${pair%%:*}" port="${pair##*:}"
    if grep -qE "^${ds}[[:space:]]" "$out"; then ok "Datastore '$ds' ya existe."
    else
      run_chcclp "$probe" <<EOF || { show_out "$probe"; die "No se pudo registrar el datastore '$ds' (¿instancia en ejecución en $DS_HOST:$port?)."; }
add access datastore name $ds hostname $DS_HOST port $port;
add access connection username $AS_USER datastore $ds dbuser $CDC_USER dbpassword $DB_PASS;
EOF
      ok "Datastore '$ds' registrado ($DS_HOST:$port) con su conexión."
    fi
  done

  if run_chcclp "$probe" <<< "$(ctx)"; then ok "La suscripción '$SUB' ya existe."
  else
    run_chcclp "$probe" <<EOF || { show_out "$probe"; die "No se pudo crear la suscripción '$SUB'."; }
connect datastore name $SRC_DS context source;
connect datastore name $TGT_DS context target;
add subscription name $SUB;
EOF
    ok "Suscripción '$SUB' creada."
  fi

  run_chcclp "$probe" <<EOF || true
$(ctx)
list table mappings;
EOF
  for t in "${DEMO_TABLES[@]}"; do
    if grep -qiE "^${sch}\.${t}[[:space:]]" "$probe"; then ok "Mapeo $sch.$t ya existe."
    else
      run_chcclp "$out" <<EOF || { show_out "$out"; die "No se pudo mapear $sch.$t."; }
$(ctx)
add table mapping sourceSchema $sch sourceTable $t targetSchema $sch targetTable $t;
EOF
      ok "Mapeo $sch.$t creado."
    fi
  done
}

cmd_refresh() {
  header "Refresh inicial (carga de las tablas existentes)"
  local out="$TMPD/o.refresh" sch="$IFX_USER" t body=""
  for t in "${DEMO_TABLES[@]}"; do
    body+="select table mapping sourceSchema $sch sourceTable $t;"$'\n'"flag refresh;"$'\n'
  done
  run_chcclp "$out" <<EOF || { show_out "$out"; die "Falló el refresh."; }
$(ctx)
$body
start refresh wait 30;
monitor subscription refresh;
EOF
  show_out "$out" | grep -E 'informix|SOURCE TABLE|---' || true
  ok "Refresh solicitado. Compare con: sudo ./scripts/demo_workload.sh counts"
}

cmd_start() {
  header "Mirroring continuo"
  local out="$TMPD/o.start"
  run_chcclp "$out" <<EOF || { show_out "$out"; die "No se pudo iniciar el mirroring."; }
$(ctx)
start mirroring;
EOF
  ok "Mirroring solicitado; esperando a que la suscripción pase a activa..."
  sleep 15
}

cmd_status() {
  header "Estado de la suscripción '$SUB'"
  local out="$TMPD/o.status"
  run_chcclp "$out" <<EOF || { show_out "$out"; die "No se pudo consultar el estado de la suscripción."; }
$(ctx)
list table mappings;
monitor replication;
EOF
  show_out "$out" | grep -vE '^\s*Repl >'
  # Las métricas de actividad solo existen con la suscripción en mirroring
  run_chcclp "$out" <<< "$(ctx)"$'\n'"monitor subscription activity;" \
    && show_out "$out" | grep -E 'inserts|updates|deletes' || info "Sin métricas de actividad (la suscripción no está en mirroring)."
}

case "$CMD" in
  user)    cmd_user ;;
  setup)   cmd_setup ;;
  refresh) cmd_refresh ;;
  start)   cmd_start ;;
  status)  cmd_status ;;
  all)     cmd_setup; cmd_refresh; cmd_start; cmd_status ;;
esac
