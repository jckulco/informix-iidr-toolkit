#!/usr/bin/env bash
# =============================================================================
# uninstall_informix.sh
#
# Detiene y, opcionalmente, elimina la instalación creada por este toolkit.
# Por defecto SOLO detiene el motor y deshabilita el servicio (no borra nada).
#
# Uso:
#   sudo ./scripts/uninstall_informix.sh [opciones]
#
# Opciones:
#   --config ARCHIVO    Archivo de configuración (defecto: config/toolkit.conf)
#   --remove-install    Elimina INFORMIXDIR, el entorno global y los ajustes de SO del toolkit
#   --purge-data        Elimina DATA_DIR (chunks, archives y backups de logs) — IRREVERSIBLE
#   --remove-user       Elimina el usuario del motor (y CDC_USER si es distinto) y las credenciales
#   --all               Equivale a --remove-install --purge-data --remove-user
#   -y, --yes           No pedir confirmaciones
#   -h, --help          Esta ayuda
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

RM_INSTALL=no; PURGE=no; RM_USER=no; CLI_YES=""
while (( $# )); do
  case "$1" in
    --config)         [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --remove-install) RM_INSTALL=yes; shift ;;
    --purge-data)     PURGE=yes; shift ;;
    --remove-user)    RM_USER=yes; shift ;;
    --all)            RM_INSTALL=yes; PURGE=yes; RM_USER=yes; shift ;;
    -y|--yes)         CLI_YES=yes; shift ;;
    -h|--help)        usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_YES" ]] || ASSUME_YES=yes
validate_config
export_config
require_root
setup_logging uninstall
enable_err_trap

# safe_rm_tree RUTA — elimina un árbol solo si es una ruta absoluta de al menos 2 niveles
safe_rm_tree() {
  local p="$1"
  [[ "$p" =~ ^/[^/]+/[^/]+ ]] || die "Se rechaza eliminar '$p' (ruta demasiado corta)."
  [[ -e "$p" ]] || { info "No existe $p"; return 0; }
  rm -rf -- "$p"; ok "Eliminado: $p"
}

header "Desinstalación (instancia '$SERVERNAME')"
info "Acciones: detener=sí · eliminar instalación=$RM_INSTALL · borrar datos=$PURGE · borrar usuario=$RM_USER"
if [[ "$RM_INSTALL" == "yes" || "$PURGE" == "yes" || "$RM_USER" == "yes" ]]; then
  warn "Se realizarán eliminaciones. Datos en DATA_DIR=$DATA_DIR · INFORMIXDIR=$INFORMIXDIR"
  confirm "¿Confirma la desinstalación?" || die "Cancelado."
fi

# 1. Detener el motor
if [[ -x "$INFORMIXDIR/bin/onmode" ]] && id "$IFX_USER" >/dev/null 2>&1; then
  if is_online; then
    info "Deteniendo el motor (onmode -ky)..."
    as_ifx 'onmode -ky' || warn "onmode -ky devolvió error."
    sleep 3
  fi
  as_ifx 'onclean -ky' >/dev/null 2>&1 || true
  ok "Motor detenido."
fi

# 2. Servicio
if [[ -f /etc/systemd/system/informix.service ]]; then
  if [[ -d /run/systemd/system ]] && command -v systemctl >/dev/null 2>&1; then
    systemctl disable informix.service >/dev/null 2>&1 || true
  fi
  rm -f /etc/systemd/system/informix.service
  rm -rf /usr/local/libexec/informix-toolkit
  [[ -d /run/systemd/system ]] && systemctl daemon-reload >/dev/null 2>&1 || true
  ok "Servicio informix.service eliminado."
fi

# 3. Instalación y ajustes
if [[ "$RM_INSTALL" == "yes" ]]; then
  safe_rm_tree "$INFORMIXDIR"
  rm -f /etc/profile.d/informix.sh /etc/security/limits.d/90-informix-toolkit.conf /etc/sysctl.d/90-informix-toolkit.conf
  ok "Entorno global y ajustes de SO del toolkit eliminados."
fi

# 4. Datos
if [[ "$PURGE" == "yes" ]]; then safe_rm_tree "$DATA_DIR"; fi

# 5. Usuario
if [[ "$RM_USER" == "yes" ]]; then
  for u in "$IFX_USER" "$CDC_USER"; do
    if id "$u" >/dev/null 2>&1; then userdel -r "$u" 2>/dev/null || userdel "$u" || warn "No se pudo eliminar el usuario $u"; ok "Usuario $u eliminado."; fi
    [[ "$CDC_USER" == "$IFX_USER" ]] && break
  done
  getent group "$IFX_GROUP" >/dev/null && groupdel "$IFX_GROUP" 2>/dev/null || true
  rm -f "$CREDENTIALS_FILE"
  ok "Credenciales eliminadas."
fi

ok "Desinstalación finalizada."
