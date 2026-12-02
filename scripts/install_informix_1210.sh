#!/usr/bin/env bash
# =============================================================================
# install_informix_1210.sh
#
# Instala IBM Informix 12.10 de forma desatendida, aplica su licencia/edición y lo
# deja configurado para actuar como SOURCE y/o TARGET de IBM InfoSphere Data
# Replication (IIDR / CDC Replication Engine for Informix) 11.4.
#
# Uso:
#   sudo ./scripts/install_informix_1210.sh [opciones]
#
# Opciones:
#   --config ARCHIVO   Archivo de configuración (defecto: config/toolkit.conf)
#   --role R           source | target | both (defecto: both)
#   --skip-license     No aplicar paquete de licencia/edición
#   --force-reinit     Reinicializa el disco del motor (DESTRUYE los datos)
#   --plan             Muestra el plan resuelto y sale sin modificar nada
#   -y, --yes          No pedir confirmaciones
#   -h, --help         Esta ayuda
#
# Toda variable de config/toolkit.conf.example puede definirse también por entorno
# (el entorno tiene prioridad). Ver docs/CONFIGURACION.md.
#
# El instalador es idempotente: puede volver a ejecutarse y omite lo ya hecho.
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

TOTAL_STEPS=12
MARK_INIT_NAME=".toolkit_initialized"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

# -----------------------------------------------------------------------------
# Argumentos
# -----------------------------------------------------------------------------
PLAN_ONLY=no; CLI_ROLE=""; CLI_SKIP_LIC=no; CLI_YES=""; CLI_FORCE=""
while (( $# )); do
  case "$1" in
    --config)       [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --role)         [[ $# -ge 2 ]] || die "--role requiere un valor";   CLI_ROLE="$2"; shift 2 ;;
    --skip-license) CLI_SKIP_LIC=yes; shift ;;
    --force-reinit) CLI_FORCE=yes; shift ;;
    --plan|--dry-run) PLAN_ONLY=yes; shift ;;
    -y|--yes)       CLI_YES=yes; shift ;;
    -h|--help)      usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_ROLE"  ]] || ROLE="$CLI_ROLE"
[[ "$CLI_SKIP_LIC" == "no" ]] || LICENSE_MODE=skip
[[ -z "$CLI_YES"   ]] || ASSUME_YES=yes
[[ -z "$CLI_FORCE" ]] || FORCE_REINIT=yes
ONCONFIG_FILE="onconfig.${SERVERNAME}"
validate_config
resolve_listen_addr
export_config

CONF_ONCONFIG="$INFORMIXDIR/etc/$ONCONFIG_FILE"
ROOT_CHUNK="$DATA_DIR/rootdbs.000"
MARK_INIT="$INFORMIXDIR/etc/$MARK_INIT_NAME"

# -----------------------------------------------------------------------------
# Plan (sin cambios en el sistema)
# -----------------------------------------------------------------------------
print_plan() {
  local ids lic rc=0
  header "PLAN DE INSTALACIÓN (no se modificará nada)"
  printf '  %-22s %s\n' "Archivo de config:" "${CONF_LOADED:-<ninguno; se usan defaults/entorno>}"
  printf '  %-22s %s\n' "Rol IIDR:" "$ROLE"
  printf '  %-22s %s\n' "INFORMIXDIR:" "$INFORMIXDIR"
  printf '  %-22s %s\n' "Usuario del motor:" "$IFX_USER:$IFX_GROUP"
  printf '  %-22s %s\n' "Servidor / número:" "$SERVERNAME / $SERVERNUM"
  printf '  %-22s %s\n' "Escucha (sqlhosts):" "onsoctcp $EFFECTIVE_LISTEN_ADDR $PORT"
  printf '  %-22s %s\n' "DATA_DIR:" "$DATA_DIR"
  printf '  %-22s %s\n' "Tamaños (MB):" "root=$ROOT_SIZE_MB data=$DATA_SIZE_MB sbspace=$SBSPACE_SIZE_MB temp=$TEMP_SIZE_MB"
  printf '  %-22s %s\n' "Logical logs:" "$LOGFILES x ${LOGSIZE_MB} MB; physlog ${PHYSFILE_MB} MB"
  role_has_source && printf '  %-22s %s\n' "BD source:" "$SRC_DB"
  role_has_target && printf '  %-22s %s\n' "BD target:" "$TGT_DB"
  printf '  %-22s %s\n' "Usuario IIDR:" "$CDC_USER"
  printf '  %-22s %s\n' "Modo de licencia:" "$LICENSE_MODE"
  ids="$(detect_ids_media 2>/dev/null)" || rc=$?
  case "$rc" in
    0) printf '  %-22s %s\n' "Medio del servidor:" "$ids" ;;
    2) printf '  %-22s %s\n' "Medio del servidor:" "AMBIGUO (varios candidatos): defina IDS_MEDIA" ;;
    *) printf '  %-22s %s\n' "Medio del servidor:" "NO ENCONTRADO en $MEDIA_DIR" ;;
  esac
  lic="$(detect_license_media 2>/dev/null)" || lic=""
  printf '  %-22s %s\n' "Medio de licencia:" "${lic:-<ninguno>}"
  echo
  info "Fases: 1 Preflight · 2 Paquetes · 3 Ajustes de SO · 4 Usuario · 5 Instalación del servidor ·"
  info "       6 Licencia · 7 Entorno/sqlhosts · 8 Chunks+onconfig · 9 Inicialización ·"
  info "       10 Espacios, syscdcv1 y bases CDC · 11 Servicio+firewall · 12 Verificación"
}

if [[ "$PLAN_ONLY" == "yes" ]]; then print_plan; exit 0; fi

require_root
setup_logging install
enable_err_trap

# -----------------------------------------------------------------------------
# FASE 1 — Preflight
# -----------------------------------------------------------------------------
phase_preflight() {
  step 1 $TOTAL_STEPS "Verificaciones previas"
  [[ "$(uname -m)" == "x86_64" ]] || die "Arquitectura $(uname -m) no soportada por este toolkit (se requiere x86_64)."
  case "$(os_family)" in
    rhel|debian) ok "SO: $(. /etc/os-release; echo "${PRETTY_NAME:-desconocido}")" ;;
    *) warn "SO no probado por el toolkit (se soporta familia RHEL y Debian/Ubuntu). Se continúa bajo su responsabilidad." ;;
  esac

  local mem; mem="$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)"
  if (( mem < 2048 )); then warn "Memoria: ${mem} MB (se recomiendan >= 4096 MB)."; else ok "Memoria: ${mem} MB"; fi

  local need_data=$(( ROOT_SIZE_MB + DATA_SIZE_MB + SBSPACE_SIZE_MB + TEMP_SIZE_MB + 512 ))
  local free_data free_inst
  free_data="$(free_mb "$DATA_DIR")"; free_inst="$(free_mb "$INFORMIXDIR")"
  (( free_data >= need_data )) || die "Espacio insuficiente para DATA_DIR ($DATA_DIR): ${free_data} MB libres, se requieren ~${need_data} MB."
  ok "Espacio en DATA_DIR: ${free_data} MB libres (requeridos ~${need_data} MB)"
  if [[ ! -x "$INFORMIXDIR/bin/oninit" ]]; then
    (( free_inst >= 3072 )) || die "Espacio insuficiente para INFORMIXDIR ($INFORMIXDIR): ${free_inst} MB libres, se requieren >= 3072 MB."
    ok "Espacio en INFORMIXDIR: ${free_inst} MB libres"
  fi

  if [[ -x "$INFORMIXDIR/bin/oninit" ]]; then
    ok "Informix ya instalado en $INFORMIXDIR (no se requiere medio de instalación)"
  else
    local ids rc=0
    ids="$(detect_ids_media)" || rc=$?
    case "$rc" in
      0) ok "Medio del servidor: $ids" ;;
      2) die "Se encontraron varios medios candidatos en $MEDIA_DIR (listados arriba). Defina IDS_MEDIA=/ruta/exacta." ;;
      *) die "No se encontró el medio de instalación de Informix 12.10 en $MEDIA_DIR. Copie el instalador allí o defina IDS_MEDIA. Ver docs/INSTALACION.md." ;;
    esac
  fi

  if ! is_online 2>/dev/null; then
    if port_listening "$PORT"; then
      die "El puerto $PORT ya está en uso por otro proceso. Cambie PORT en la configuración."
    fi
  fi
  ok "Puerto $PORT disponible (o ya en uso por este motor)"
}

# -----------------------------------------------------------------------------
# FASE 2 — Paquetes
# -----------------------------------------------------------------------------
ensure_so_compat_lib() {  # ensure_so_compat_lib nombre version_requerida version_disponible
  local lib="$1" want="$2" have="$3" f d
  if ldconfig -p 2>/dev/null | grep -q "lib${lib}\.so\.${want}\b"; then return 0; fi
  f="$(find /usr/lib64 /lib64 /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu -maxdepth 1 -name "lib${lib}.so.${have}*" 2>/dev/null | head -1)"
  if [[ -n "$f" ]]; then
    d="$(dirname "$f")"
    ln -sf "$(basename "$f")" "$d/lib${lib}.so.${want}"
    ldconfig
    ok "Enlace de compatibilidad: $d/lib${lib}.so.${want} -> $(basename "$f")"
  else
    warn "No se encontró lib${lib}.so.${have}* para crear el enlace lib${lib}.so.${want}."
  fi
}

phase_packages() {
  step 2 $TOTAL_STEPS "Instalando dependencias del sistema"
  if [[ "$SKIP_PACKAGES" == "yes" ]]; then
    info "SKIP_PACKAGES=yes: se omiten paquetes y enlaces de compatibilidad (el sistema debe estar preparado)."
    return 0
  fi
  detect_pkg_mgr
  [[ -n "$PKG_MGR" ]] || die "No se encontró dnf/yum/apt-get."
  case "$(os_family)" in
    debian)
      apt-get update -qq || warn "apt-get update falló; se continúa con los índices existentes."
      pkg_try unzip tar bc ksh iproute2 procps net-tools libpam0g libstdc++6
      pkg_any libaio1 libaio1t64 >/dev/null || warn "No se pudo instalar libaio."
      pkg_any libncurses5 libtinfo5 >/dev/null || warn "libncurses5 no disponible (se intentará un enlace de compatibilidad)."
      ;;
    *)
      pkg_try unzip tar bc ksh iproute procps-ng net-tools pam libgcc libstdc++ libaio ncurses-libs libnsl libxcrypt-compat
      pkg_try ncurses-compat-libs
      ;;
  esac
  # Informix 12.10 enlaza contra libncurses/libtinfo .so.5 y libaio.so.1: en distros recientes se crean enlaces
  ensure_so_compat_lib ncurses 5 6
  ensure_so_compat_lib tinfo   5 6
  ensure_so_compat_lib aio     1 1t64
  ok "Dependencias listas"
}

# -----------------------------------------------------------------------------
# FASE 3 — Ajustes de SO
# -----------------------------------------------------------------------------
phase_tune_os() {
  step 3 $TOTAL_STEPS "Ajustes de sistema operativo"
  if [[ "$TUNE_OS" != "yes" ]]; then info "TUNE_OS=no: se omiten ajustes."; return 0; fi
  local lim=/etc/security/limits.d/90-informix-toolkit.conf
  {
    echo "# Generado por informix-iidr-toolkit"
    for u in "$IFX_USER" "$CDC_USER"; do
      echo "$u soft nofile 65536"; echo "$u hard nofile 65536"
      echo "$u soft nproc  16384"; echo "$u hard nproc  16384"
    done | awk '!seen[$0]++'
  } > "$lim"
  chmod 644 "$lim"; ok "Límites de recursos: $lim"

  local shmmax; shmmax="$(sysctl -n kernel.shmmax 2>/dev/null || echo 0)"
  # Comparar por longitud de dígitos: en RHEL 9 el valor por defecto es ~2^64 y desbordaría la aritmética de bash.
  if [[ "$shmmax" =~ ^[0-9]+$ ]] && (( ${#shmmax} < 10 || (${#shmmax} == 10 && shmmax < 2147483648) )); then
    printf 'kernel.shmmax = 4294967296\nkernel.shmall = 1048576\n' > /etc/sysctl.d/90-informix-toolkit.conf
    sysctl -q -p /etc/sysctl.d/90-informix-toolkit.conf >/dev/null 2>&1 || warn "No se pudo aplicar sysctl; reinicie o aplíquelo manualmente."
    ok "kernel.shmmax elevado a 4 GiB (valor previo: $shmmax)"
  else
    ok "kernel.shmmax adecuado ($shmmax)"
  fi
}

# -----------------------------------------------------------------------------
# FASE 4 — Usuario
# -----------------------------------------------------------------------------
phase_user() {
  step 4 $TOTAL_STEPS "Usuario y grupo del motor"
  resolve_ifx_credentials
  if ! getent group "$IFX_GROUP" >/dev/null; then
    if [[ -n "$IFX_GID" ]]; then groupadd -g "$IFX_GID" "$IFX_GROUP"; else groupadd "$IFX_GROUP"; fi
    ok "Grupo '$IFX_GROUP' creado."
  fi
  ensure_os_user "$IFX_USER" "$IFX_PASS" "$IFX_GROUP" "$IFX_UID" "$IFX_HOME"
  chmod 750 "$IFX_HOME" 2>/dev/null || true
  ok "Usuario '$IFX_USER' listo. Credenciales en $CREDENTIALS_FILE (modo 600)."
}

# -----------------------------------------------------------------------------
# FASE 5 — Instalación del servidor
# -----------------------------------------------------------------------------
set_prop() {  # set_prop ARCHIVO CLAVE VALOR
  local f="$1" k="$2" v="$3" tmp; tmp="$(mktemp)"
  { [[ -f "$f" ]] && grep -v "^${k}=" "$f" || true; } > "$tmp"
  printf '%s=%s\n' "$k" "$v" >> "$tmp"; cat "$tmp" > "$f"; rm -f "$tmp"
}

phase_install_server() {
  step 5 $TOTAL_STEPS "Instalación silenciosa de Informix 12.10 en $INFORMIXDIR"
  if [[ -x "$INFORMIXDIR/bin/oninit" ]]; then
    ok "Informix ya instalado; se omite."
    fix_permissions; return 0
  fi

  local media root inst props
  media="$(detect_ids_media)"
  info "Medio: $media"
  rm -rf "$STAGE_DIR/ids"; mkdir -p "$STAGE_DIR/ids" "$STAGE_DIR/iatmp"; chmod 755 "$STAGE_DIR"
  if [[ -d "$media" ]]; then
    root="$media"
  else
    info "Descomprimiendo (puede tardar unos minutos)..."
    case "$media" in
      *.zip)          unzip -oq "$media" -d "$STAGE_DIR/ids" ;;
      *.tar)          tar --no-same-owner -xf  "$media" -C "$STAGE_DIR/ids" ;;
      *.tar.gz|*.tgz) tar --no-same-owner -xzf "$media" -C "$STAGE_DIR/ids" ;;
      *) die "Formato de medio no reconocido: $media (se admite .tar, .tar.gz, .tgz, .zip o un directorio ya extraído)." ;;
    esac
    unpack_nested "$STAGE_DIR/ids"
    root="$STAGE_DIR/ids"
  fi
  inst="$(find "$root" -name ids_install -type f 2>/dev/null | head -1 || true)"
  [[ -n "$inst" ]] || die "No se encontró 'ids_install' en el medio. Inspeccione: find '$root' -maxdepth 4"
  chmod -R a+rX "$STAGE_DIR" 2>/dev/null || true
  chmod +x "$inst"

  # Archivo de respuestas: parte del bundle.properties del medio y fuerza lo necesario.
  # (No se llama bundle.properties ni ids.properties: IBM lo desaconseja.)
  props="$STAGE_DIR/toolkit_silent.properties"
  if [[ -f "$(dirname "$inst")/bundle.properties" ]]; then cp "$(dirname "$inst")/bundle.properties" "$props"; else : > "$props"; fi
  set_prop "$props" LICENSE_ACCEPTED TRUE
  set_prop "$props" USER_INSTALL_DIR "$INFORMIXDIR"
  # El toolkit crea e inicializa su propia instancia; el instalador no debe crear una de demostración
  set_prop "$props" IDS_INSTANCE_CREATE 0
  set_prop "$props" IDS_INSTANCE_INIT 0

  local extra=()
  [[ "$SKIP_PREREQ_CHECK" == "yes" ]] && extra+=(-DPRQCHECK=FALSE)
  mkdir -p "$INFORMIXDIR"
  info "Ejecutando ids_install -i silent ..."
  if ! ( cd "$(dirname "$inst")" && IATEMPDIR="$STAGE_DIR/iatmp" ./ids_install -i silent -f "$props" \
          -DLICENSE_ACCEPTED=TRUE -DUSER_INSTALL_DIR="$INFORMIXDIR" "${extra[@]}" ); then
    err "ids_install falló."
    err "Si el error es de prerrequisitos del SO, reintente con SKIP_PREREQ_CHECK=yes (usa -DPRQCHECK=FALSE)."
    err "Revise también los logs de instalación en /tmp (ids_install*.log) y $STAGE_DIR."
    exit 1
  fi
  [[ -x "$INFORMIXDIR/bin/oninit" ]] || die "La instalación terminó pero no existe $INFORMIXDIR/bin/oninit."
  fix_permissions
  ok "Informix instalado en $INFORMIXDIR"
}

# -----------------------------------------------------------------------------
# FASE 6 — Licencia / edición
# -----------------------------------------------------------------------------
phase_license() {
  step 6 $TOTAL_STEPS "Licencia / edición"
  TK_CHILD=1 "$SCRIPT_DIR/apply_license.sh" --no-restart
}

# -----------------------------------------------------------------------------
# FASE 7 — Entorno, sqlhosts y resolución de nombres
# -----------------------------------------------------------------------------
phase_env() {
  step 7 $TOTAL_STEPS "Entorno del usuario, sqlhosts y resolución de nombres"
  local envf="$IFX_HOME/.informix_env" prof="$IFX_HOME/.bash_profile"
  cat > "$envf" <<EOF
# Generado por informix-iidr-toolkit
export INFORMIXDIR=$INFORMIXDIR
export INFORMIXSERVER=$SERVERNAME
export ONCONFIG=$ONCONFIG_FILE
export INFORMIXSQLHOSTS=\$INFORMIXDIR/etc/sqlhosts
export DB_LOCALE=$DB_LOCALE
export CLIENT_LOCALE=$CLIENT_LOCALE
export INFORMIXTERM=terminfo
export PATH=\$INFORMIXDIR/bin:\$PATH
export LD_LIBRARY_PATH=\$INFORMIXDIR/lib:\$INFORMIXDIR/lib/esql\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
EOF
  touch "$prof"
  if ! grep -q '\.informix_env' "$prof"; then
    printf '\n[ -f ~/.bashrc ] && . ~/.bashrc\n[ -f ~/.informix_env ] && . ~/.informix_env\n' >> "$prof"
  fi
  chown "$IFX_USER:$IFX_GROUP" "$envf" "$prof"; chmod 644 "$envf"

  # Entorno global (otros usuarios y el usuario de IIDR, si es distinto)
  cat > /etc/profile.d/informix.sh <<EOF
# Generado por informix-iidr-toolkit
export INFORMIXDIR=$INFORMIXDIR
export INFORMIXSERVER=$SERVERNAME
export ONCONFIG=$ONCONFIG_FILE
export INFORMIXSQLHOSTS=\$INFORMIXDIR/etc/sqlhosts
export DB_LOCALE=$DB_LOCALE
export CLIENT_LOCALE=$CLIENT_LOCALE
export PATH=\$INFORMIXDIR/bin:\$PATH
export LD_LIBRARY_PATH=\$INFORMIXDIR/lib:\$INFORMIXDIR/lib/esql\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
EOF
  chmod 644 /etc/profile.d/informix.sh

  # sqlhosts: una sola entrada TCP. Los clientes locales usan la misma IP/host que los remotos.
  local sh="$INFORMIXDIR/etc/sqlhosts"
  [[ -f "$sh" ]] || touch "$sh"
  set_sqlhosts_entry "$sh" "$SERVERNAME" onsoctcp "$EFFECTIVE_LISTEN_ADDR" "$PORT"
  chown "$IFX_USER:$IFX_GROUP" "$sh"; chmod 644 "$sh"
  ok "sqlhosts: $SERVERNAME onsoctcp $EFFECTIVE_LISTEN_ADDR $PORT"

  # Informix necesita resolver el hostname de la máquina a una IPv4
  local hn; hn="$(hostname)"
  if getent ahostsv4 "$hn" >/dev/null 2>&1; then
    ok "El hostname '$hn' resuelve a IPv4."
  else
    printf '%s %s  # informix-iidr-toolkit\n' "$(detect_host_ip)" "$hn" >> /etc/hosts
    ok "Se agregó '$hn' a /etc/hosts."
  fi
  if [[ ! "$EFFECTIVE_LISTEN_ADDR" =~ ^[0-9.]+$ && ! "$EFFECTIVE_LISTEN_ADDR" =~ : ]]; then
    getent hosts "$EFFECTIVE_LISTEN_ADDR" >/dev/null 2>&1 || warn "LISTEN_ADDR '$EFFECTIVE_LISTEN_ADDR' no resuelve por DNS//etc/hosts."
  fi
}

# -----------------------------------------------------------------------------
# FASE 8 — Chunks y onconfig
# -----------------------------------------------------------------------------
phase_chunks_onconfig() {
  step 8 $TOTAL_STEPS "Chunks y archivo onconfig ($ONCONFIG_FILE)"
  prepare_data_dir
  make_chunk "$ROOT_CHUNK"

  if [[ -f "$MARK_INIT" && -f "$CONF_ONCONFIG" ]]; then
    ok "Instancia ya inicializada por el toolkit: se conserva $CONF_ONCONFIG (los parámetros de disco no se pueden cambiar en caliente)."
    return 0
  fi
  [[ -f "$INFORMIXDIR/etc/onconfig.std" ]] || die "No existe $INFORMIXDIR/etc/onconfig.std"
  cp -f "$INFORMIXDIR/etc/onconfig.std" "$CONF_ONCONFIG"

  local f="$CONF_ONCONFIG"
  set_onconfig ROOTNAME        rootdbs                              "$f"
  set_onconfig ROOTPATH        "$ROOT_CHUNK"                        "$f"
  set_onconfig ROOTOFFSET      0                                    "$f"
  set_onconfig ROOTSIZE        "$(( ROOT_SIZE_MB * 1024 ))"         "$f"
  set_onconfig SERVERNUM       "$SERVERNUM"                         "$f"
  set_onconfig DBSERVERNAME    "$SERVERNAME"                        "$f"
  set_onconfig DBSERVERALIASES ""                                   "$f"
  set_onconfig MSGPATH         "$INFORMIXDIR/tmp/online.log"        "$f"
  set_onconfig TAPEDEV         "$DATA_DIR/backup"                   "$f"
  set_onconfig TAPESIZE        0                                    "$f"
  set_onconfig LTAPEDEV        "$DATA_DIR/logbackup"                "$f"
  set_onconfig LTAPESIZE       0                                    "$f"
  set_onconfig LOGFILES        "$LOGFILES"                          "$f"
  set_onconfig LOGSIZE         "$(( LOGSIZE_MB * 1024 ))"           "$f"
  set_onconfig PHYSFILE        "$(( PHYSFILE_MB * 1024 ))"          "$f"
  # El motor agrega logical logs si se llenan (evita bloqueos durante cargas iniciales de IIDR)
  set_onconfig DYNAMIC_LOGS    2                                    "$f"
  apply_extra_onconfig "$f"
  chown "$IFX_USER:$IFX_GROUP" "$f"
  chmod 660 "$f"   # Informix rechaza 600 ("too secure") y no admite o+w

  # Respaldo automático de logical logs: evita que el motor se bloquee con todos los logs llenos
  local alarm="$INFORMIXDIR/etc/alarmprogram.sh"
  if [[ -f "$alarm" ]]; then
    if grep -qE '^BACKUPLOGS=' "$alarm"; then sed -i -E 's/^BACKUPLOGS=.*/BACKUPLOGS=Y/' "$alarm"
    else warn "alarmprogram.sh no define BACKUPLOGS; configure el respaldo de logical logs manualmente."; fi
    set_onconfig ALARMPROGRAM "$alarm" "$f"
  else
    warn "No existe $alarm: configure ALARMPROGRAM/respaldo de logical logs manualmente."
  fi
  fix_permissions
  ok "onconfig generado: $f"
}

# -----------------------------------------------------------------------------
# FASE 9 — Inicialización
# -----------------------------------------------------------------------------
init_failed() {
  err "El motor no llegó a On-Line. Últimas líneas de $INFORMIXDIR/tmp/online.log:"
  online_log_tail 40
  die "Inicialización fallida. Consulte docs/TROUBLESHOOTING.md."
}

phase_init() {
  step 9 $TOTAL_STEPS "Inicialización del motor"
  if is_online; then ok "El motor ya está On-Line; se omite."; return 0; fi

  as_ifx 'onclean -ky' >/dev/null 2>&1 || true   # limpia memoria compartida de intentos previos

  if [[ "$FORCE_REINIT" == "yes" ]]; then
    warn "FORCE_REINIT=yes: se reinicializará el disco y SE PERDERÁN todos los datos de $DATA_DIR."
    confirm "¿Confirma la destrucción de los datos de la instancia '$SERVERNAME'?" || die "Cancelado por el usuario."
    : > "$ROOT_CHUNK"; make_chunk "$ROOT_CHUNK"; rm -f "$MARK_INIT"
  fi

  if [[ -f "$MARK_INIT" ]]; then
    info "Instancia inicializada previamente: arranque normal (oninit -y)."
    as_ifx 'oninit -y' || init_failed
  elif [[ -s "$ROOT_CHUNK" ]]; then
    warn "El chunk raíz ya contiene datos pero no hay marca de inicialización del toolkit."
    info "Se intenta un arranque normal (oninit -y), sin inicializar disco."
    as_ifx 'oninit -y' || {
      online_log_tail 30
      die "No se pudo arrancar la instancia existente. Para reinicializar (DESTRUYE datos) use --force-reinit."
    }
  else
    info "Primera inicialización de disco (oninit -ivy)..."
    as_ifx 'oninit -ivy' || init_failed
  fi

  wait_online 180 || init_failed
  touch "$MARK_INIT"; chown "$IFX_USER:$IFX_GROUP" "$MARK_INIT"
  ok "Motor On-Line: $(ifx_build_version)"
}

# -----------------------------------------------------------------------------
# FASE 10 — Espacios, syscdcv1 y bases CDC (delegado a configure_cdc.sh)
# -----------------------------------------------------------------------------
phase_cdc() {
  step 10 $TOTAL_STEPS "Dbspaces, sbspace, syscdcv1 y bases de datos (rol: $ROLE)"
  TK_CHILD=1 "$SCRIPT_DIR/configure_cdc.sh" --role "$ROLE"
}

# -----------------------------------------------------------------------------
# FASE 11 — Servicio systemd y firewall
# -----------------------------------------------------------------------------
phase_service_firewall() {
  step 11 $TOTAL_STEPS "Servicio systemd y firewall"
  local libexec=/usr/local/libexec/informix-toolkit wrapper
  wrapper="$libexec/ifx_service.sh"
  mkdir -p "$libexec"; chmod 755 "$libexec"
  cat > "$wrapper" <<'EOF'
#!/bin/bash
# Generado por informix-iidr-toolkit — envoltorio idempotente para systemd
# shellcheck disable=SC1091
. /etc/profile.d/informix.sh
case "${1:-}" in
  start)  onstat - >/dev/null 2>&1; [ "$?" = "5" ] && exit 0; exec oninit -y ;;
  stop)   onmode -ky; exit 0 ;;
  status) exec onstat - ;;
  *) echo "uso: $0 {start|stop|status}" >&2; exit 2 ;;
esac
EOF
  chown root:root "$wrapper"; chmod 755 "$wrapper"

  cat > /etc/systemd/system/informix.service <<EOF
[Unit]
Description=IBM Informix 12.10 ($SERVERNAME)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
User=$IFX_USER
Group=$IFX_GROUP
LimitNOFILE=65536
ExecStart=$wrapper start
ExecStop=$wrapper stop
TimeoutStartSec=300
TimeoutStopSec=300

[Install]
WantedBy=multi-user.target
EOF
  chmod 644 /etc/systemd/system/informix.service

  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload
    systemctl enable informix.service >/dev/null 2>&1 || warn "No se pudo habilitar informix.service."
    systemctl start informix.service  >/dev/null 2>&1 || warn "systemctl start informix.service falló (el motor ya corre; revise 'systemctl status informix')."
    ok "Servicio informix.service creado y habilitado (systemctl {start|stop|status} informix)."
  else
    warn "systemd no está activo en este sistema: se dejó la unidad en /etc/systemd/system pero no se habilitó."
  fi

  # Firewall
  local want="$OPEN_FIREWALL"
  if [[ "$want" == "auto" ]]; then
    if [[ "$EFFECTIVE_LISTEN_ADDR" == 127.* ]]; then want=no; else want=yes; fi
  fi
  if [[ "$want" == "yes" ]]; then
    if systemctl is-active --quiet firewalld 2>/dev/null; then
      firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null && firewall-cmd --reload >/dev/null
      ok "firewalld: puerto ${PORT}/tcp abierto."
    elif command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
      ufw allow "${PORT}/tcp" >/dev/null; ok "ufw: puerto ${PORT}/tcp abierto."
    else
      info "No hay firewall activo (firewalld/ufw); no se modificó nada."
    fi
  else
    info "Firewall: no se abre el puerto $PORT (escucha en loopback u OPEN_FIREWALL=no)."
  fi
  if command -v getenforce >/dev/null 2>&1 && [[ "$(getenforce 2>/dev/null)" == "Enforcing" ]]; then
    warn "SELinux en Enforcing: si hay problemas de acceso revise 'ausearch -m avc -ts recent'."
  fi
}

# -----------------------------------------------------------------------------
# FASE 12 — Verificación y resumen
# -----------------------------------------------------------------------------
VERIFY_RC=0
phase_verify() {
  step 12 $TOTAL_STEPS "Verificación de preparación para IIDR"
  TK_CHILD=1 "$SCRIPT_DIR/verify_cdc_readiness.sh" --role "$ROLE" || VERIFY_RC=$?
}

phase_summary() {
  local ver edition
  ver="$(ifx_build_version)"; edition="$(edition_name "$(edition_suffix "$ver")")"
  header "RESUMEN"
  printf '  %-20s %s\n' "Versión:"       "${ver:-desconocida} — edición: $edition"
  printf '  %-20s %s\n' "INFORMIXDIR:"   "$INFORMIXDIR"
  printf '  %-20s %s\n' "Servidor:"      "$SERVERNAME  (onsoctcp $EFFECTIVE_LISTEN_ADDR:$PORT)"
  printf '  %-20s %s\n' "Rol:"           "$ROLE"
  role_has_source && printf '  %-20s %s\n' "BD source:" "$SRC_DB"
  role_has_target && printf '  %-20s %s\n' "BD target:" "$TGT_DB"
  printf '  %-20s %s\n' "Usuario IIDR:"  "$CDC_USER"
  printf '  %-20s %s\n' "Credenciales:"  "$CREDENTIALS_FILE (solo root)"
  printf '  %-20s %s\n' "Bitácora:"      "$LOG_FILE"
  echo
  info "Siguientes pasos:"
  info "  1) sudo ./scripts/iidr_connection_info.sh      # valores para dmconfigurets / Management Console"
  info "  2) sudo ./scripts/demo_workload.sh             # generar carga de prueba"
  info "  3) Consulte docs/IIDR-SOURCE-TARGET.md         # crear instancias y suscripciones en IIDR"
}

cleanup_stage() {
  if [[ "$KEEP_STAGE" == "yes" ]]; then info "KEEP_STAGE=yes: se conserva $STAGE_DIR"; return 0; fi
  if [[ -d "$STAGE_DIR" && "$STAGE_DIR" =~ ^/[^/]+/[^/]+ ]]; then rm -rf -- "$STAGE_DIR"; info "Área temporal eliminada: $STAGE_DIR"; fi
}

# -----------------------------------------------------------------------------
header "Informix 12.10 IIDR Toolkit v$TK_VERSION — instalación (rol: $ROLE)"
[[ -n "${CONF_LOADED:-}" ]] && info "Configuración: $CONF_LOADED"
phase_preflight
phase_packages
phase_tune_os
phase_user
phase_install_server
phase_license
phase_env
phase_chunks_onconfig
phase_init
phase_cdc
phase_service_firewall
phase_verify
cleanup_stage
phase_summary

if (( VERIFY_RC != 0 )); then
  warn "La instalación terminó, pero la verificación reportó fallos (código $VERIFY_RC). Revise el detalle arriba."
  exit 3
fi
ok "Instalación completada."
