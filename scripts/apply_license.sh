#!/usr/bin/env bash
# =============================================================================
# apply_license.sh
#
# Aplica el paquete de licencia/edición de Informix (edition installer) sobre una
# instalación existente y verifica la edición resultante.
#
# El toolkit NO incluye ni genera licencias: automatiza la aplicación del paquete
# oficial al que usted tiene derecho (IBM Passport Advantage / HCL).
# Ver docs/LICENCIAMIENTO.md.
#
# Uso:
#   sudo ./scripts/apply_license.sh [opciones]
#
# Opciones:
#   --config ARCHIVO   Archivo de configuración (defecto: config/toolkit.conf)
#   --media RUTA       Paquete de licencia (.jar, .zip, .tar[.gz] o directorio)
#   --mode M           auto | required | skip   (defecto: auto)
#   --force            Reaplicar aunque ya figure como aplicado
#   --no-restart       No detener/reiniciar el motor (lo usa el instalador)
#   -y, --yes          No pedir confirmaciones
#   -h, --help         Esta ayuda
#
# Comportamiento:
#   auto      Si hay paquete de licencia lo aplica; si no, continúa con la edición del medio.
#   required  Si no hay paquete o no se obtiene la edición esperada, falla.
#   skip      No hace nada.
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

CLI_MEDIA=""; CLI_MODE=""; CLI_FORCE=""; CLI_YES=""; NO_RESTART=no
while (( $# )); do
  case "$1" in
    --config)     [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --media)      [[ $# -ge 2 ]] || die "--media requiere un valor";  CLI_MEDIA="$2"; shift 2 ;;
    --mode)       [[ $# -ge 2 ]] || die "--mode requiere un valor";   CLI_MODE="$2"; shift 2 ;;
    --force)      CLI_FORCE=yes; shift ;;
    --no-restart) NO_RESTART=yes; shift ;;
    -y|--yes)     CLI_YES=yes; shift ;;
    -h|--help)    usage; exit 0 ;;
    *) die "Opción desconocida: $1 (use --help)" ;;
  esac
done

load_config
[[ -z "$CLI_MEDIA" ]] || LIC_MEDIA="$CLI_MEDIA"
[[ -z "$CLI_MODE"  ]] || LICENSE_MODE="$CLI_MODE"
[[ -z "$CLI_FORCE" ]] || FORCE_LICENSE=yes
[[ -z "$CLI_YES"   ]] || ASSUME_YES=yes
validate_config
export_config
require_root
[[ -n "${TK_CHILD:-}" ]] || { setup_logging apply_license; enable_err_trap; }

report_edition() {
  local ver suf
  ver="$(ifx_build_version)"; suf="$(edition_suffix "$ver")"
  info "Versión del motor : ${ver:-no determinada}"
  info "Edición (sufijo)  : $(edition_name "$suf")"
  if [[ -n "$EXPECTED_EDITION" ]]; then
    if [[ "$suf" == "$EXPECTED_EDITION" ]]; then
      ok "La edición coincide con EXPECTED_EDITION=$EXPECTED_EDITION"
    elif [[ "$LICENSE_MODE" == "required" ]]; then
      die "Edición obtenida '$suf' distinta de EXPECTED_EDITION='$EXPECTED_EDITION' (LICENSE_MODE=required)."
    else
      warn "Edición obtenida '$suf' distinta de EXPECTED_EDITION='$EXPECTED_EDITION'. Revise docs/LICENCIAMIENTO.md."
    fi
  fi
}

# -----------------------------------------------------------------------------
if [[ "$LICENSE_MODE" == "skip" ]]; then
  info "LICENSE_MODE=skip: no se aplica licencia."
  exit 0
fi
[[ -x "$INFORMIXDIR/bin/oninit" ]] || die "Informix no está instalado en $INFORMIXDIR."

lic_media=""; rc=0
lic_media="$(detect_license_media)" || rc=$?
if [[ -z "$lic_media" ]]; then
  if [[ "$LICENSE_MODE" == "required" ]]; then
    die "LICENSE_MODE=required pero no se encontró paquete de licencia en $MEDIA_DIR (patrones: *_edition*.jar, *edition*.zip, *_LIC_*.zip). Defina LIC_MEDIA."
  fi
  if (( rc != 0 )) && [[ -n "$LIC_MEDIA" ]]; then die "LIC_MEDIA='$LIC_MEDIA' no existe."; fi
  warn "No se encontró paquete de licencia/edición en $MEDIA_DIR: se mantiene la edición que trae el medio instalado."
  report_edition
  exit 0
fi
info "Paquete de licencia: $lic_media"

# --- preparar el .jar del edition installer --------------------------------------
licdir="$STAGE_DIR/lic"
rm -rf "$licdir"; mkdir -p "$licdir"; chmod 755 "$STAGE_DIR"
if [[ -d "$lic_media" ]]; then
  cp -a "$lic_media/." "$licdir/"
else
  case "$lic_media" in
    *.jar)          cp -f "$lic_media" "$licdir/" ;;
    *.zip)          unzip -oq "$lic_media" -d "$licdir" ;;
    *.tar)          tar --no-same-owner -xf  "$lic_media" -C "$licdir" ;;
    *.tar.gz|*.tgz) tar --no-same-owner -xzf "$lic_media" -C "$licdir" ;;
    *) die "Formato de licencia no reconocido: $lic_media" ;;
  esac
fi
unpack_nested "$licdir"
chmod -R a+rX "$licdir"

jar="$(pick_edition_jar "$licdir")" || {
  find "$licdir" -type f ! -name '*.done' | sed 's/^/    /'
  die "No se encontró un *_edition.jar dentro del paquete de licencia (contenido listado arriba)."
}
jar_base="$(basename "$jar")"; jar_dir="$(dirname "$jar")"
jar_sum="$(sha256sum "$jar" | cut -c1-16)"
marker="$INFORMIXDIR/etc/.toolkit_license_${jar_base}_${jar_sum}"
info "Edition installer: $jar_base (sha256 ${jar_sum}…)"

if [[ -f "$marker" && "$FORCE_LICENSE" != "yes" ]]; then
  ok "Esta licencia ya fue aplicada (marca $(basename "$marker")); use --force para reaplicar."
  report_edition
  exit 0
fi

# --- JVM ----------------------------------------------------------------------------
java_bin="$(find_java || true)"
if [[ -z "$java_bin" ]]; then
  info "No hay JVM disponible: instalando OpenJDK para el edition installer..."
  detect_pkg_mgr
  case "$(os_family)" in
    debian) pkg_any openjdk-8-jre-headless openjdk-11-jre-headless openjdk-17-jre-headless >/dev/null || true ;;
    *)      pkg_any java-1.8.0-openjdk-headless java-11-openjdk-headless java-17-openjdk-headless >/dev/null || true ;;
  esac
  java_bin="$(find_java || true)"
  [[ -n "$java_bin" ]] || die "No se pudo obtener una JVM. Instale Java 8/11/17 y reintente."
fi
info "JVM: $java_bin"

# --- detener el motor si está en línea (la licencia se aplica con el motor detenido) ---
was_online=no
if is_online; then
  was_online=yes
  if [[ "$NO_RESTART" == "yes" ]]; then
    warn "El motor está en línea y se indicó --no-restart: la edición puede no activarse hasta reiniciar."
  else
    confirm "El motor está en línea. Para aplicar la licencia debe detenerse brevemente. ¿Continuar?" || die "Cancelado."
    as_ifx 'onmode -ky' || die "No se pudo detener el motor."
    sleep 3
  fi
fi

# --- aplicar -------------------------------------------------------------------------
fix_permissions   # el edition installer corre como el usuario del motor y debe poder escribir en INFORMIXDIR
info "Ejecutando el edition installer como '$IFX_USER'..."
as_ifx "cd '$jar_dir' && '$java_bin' -Djdk.util.zip.disableZip64ExtraFieldValidation=true -jar '$jar_base' -DUSER_INSTALL_DIR='$INFORMIXDIR' -DLICENSE_ACCEPTED=TRUE -i silent" \
  || die "El edition installer falló. Revise la salida anterior y docs/LICENCIAMIENTO.md."
fix_permissions
touch "$marker"; chown "$IFX_USER:$IFX_GROUP" "$marker"
ok "Paquete de licencia aplicado."

if [[ "$was_online" == "yes" && "$NO_RESTART" != "yes" ]]; then
  info "Reiniciando el motor..."
  as_ifx 'oninit -y' || { online_log_tail 30; die "No se pudo reiniciar el motor."; }
  wait_online 180 || { online_log_tail 30; die "El motor no volvió a On-Line."; }
  ok "Motor On-Line."
fi
report_edition
