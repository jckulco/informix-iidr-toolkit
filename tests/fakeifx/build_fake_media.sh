#!/usr/bin/env bash
# Construye medios FALSOS (instalador + paquete de licencia) para las pruebas del toolkit.
# Uso: build_fake_media.sh DIRECTORIO_DESTINO
# El "servidor" resultante es el simulador fakeifx.py; no es Informix.
set -euo pipefail

DEST="${1:?uso: $0 DIRECTORIO_DESTINO}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
mkdir -p "$DEST" "$W/ids" "$W/lic"

# --- instalador falso: ids_install ---------------------------------------------------------
cp "$HERE/fakeifx.py" "$W/ids/fakeifx.py"
printf 'LICENSE_ACCEPTED=FALSE\nINSTALL_TYPE=TYPICAL\nUSER_INSTALL_DIR=/opt/none\n' > "$W/ids/bundle.properties"
cat > "$W/ids/ids_install" <<'EOF'
#!/bin/bash
# ids_install FALSO: valida los mismos argumentos que usa el toolkit y siembra un INFORMIXDIR simulado
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR=""; ACCEPT=0; SILENT=0; PROPS=""
while [ $# -gt 0 ]; do
  case "$1" in
    -DUSER_INSTALL_DIR=*) DIR="${1#*=}" ;;
    -DLICENSE_ACCEPTED=TRUE) ACCEPT=1 ;;
    -i) [ "$2" = silent ] && SILENT=1; shift ;;
    -f) PROPS="$2"; shift ;;
  esac
  shift
done
[ "$SILENT" = 1 ] || { echo "fake ids_install: se esperaba -i silent"; exit 1; }
[ "$ACCEPT" = 1 ] || { echo "fake ids_install: licencia no aceptada"; exit 1; }
[ -n "$DIR" ] || { echo "fake ids_install: falta USER_INSTALL_DIR"; exit 1; }
[ -n "${IATEMPDIR:-}" ] && [ -d "$IATEMPDIR" ] || { echo "fake ids_install: IATEMPDIR no definido"; exit 1; }
[ -f "$PROPS" ] && grep -q '^LICENSE_ACCEPTED=TRUE$' "$PROPS" || { echo "fake ids_install: archivo de respuestas inválido"; exit 1; }
mkdir -p "$DIR"/{bin,etc,tmp,lib,jvm/jre/bin,jdbc/lib,.fake/state}
cp "$HERE/fakeifx.py" "$DIR/.fake/fakeifx.py"
for t in oninit onstat onmode onspaces ontape dbaccess onclean; do
  printf '#!/bin/bash\nexec python3 "$INFORMIXDIR/.fake/fakeifx.py" %s "$@"\n' "$t" > "$DIR/bin/$t"
  chmod 755 "$DIR/bin/$t"
done
cat > "$DIR/etc/onconfig.std" <<'CFG'
# onconfig.std (simulado)
ROOTNAME rootdbs   # root dbspace
ROOTPATH /dev/null
ROOTOFFSET 0
ROOTSIZE 200000
SERVERNUM 0
DBSERVERNAME
DBSERVERALIASES
MSGPATH /tmp/online.log
TAPEDEV /dev/tapedev
TAPESIZE 0
LTAPEDEV /dev/tapedev
LTAPESIZE 0
LOGFILES 6
LOGSIZE 10000
PHYSFILE 50000
DYNAMIC_LOGS 2
SBSPACENAME
DBSPACETEMP
ALARMPROGRAM /bad/old/path.sh
CFG
printf 'create database syscdcv1 with log;\n' > "$DIR/etc/syscdcv1.sql"
printf '#!/bin/sh\nBACKUPLOGS=N\nexit 0\n' > "$DIR/etc/alarmprogram.sh"; chmod 755 "$DIR/etc/alarmprogram.sh"
printf 'JDBC' > "$DIR/jdbc/lib/ifxjdbc.jar"
cat > "$DIR/jvm/jre/bin/java" <<'JAVA'
#!/bin/bash
# java FALSO: solo entiende "-jar X_edition.jar -DUSER_INSTALL_DIR=... -DLICENSE_ACCEPTED=TRUE -i silent"
jar=""; lic=0; dir=""
while [ $# -gt 0 ]; do
  case "$1" in -jar) jar="$2"; shift ;; -DLICENSE_ACCEPTED=TRUE) lic=1 ;; -DUSER_INSTALL_DIR=*) dir="${1#*=}" ;; esac
  shift
done
[ -f "$jar" ] || { echo "fake java: no se puede abrir '$jar'"; exit 1; }
[ "$lic" = 1 ] || { echo "fake java: licencia no aceptada"; exit 1; }
[ -w "$dir/.fake/state" ] || { echo "fake java: sin permiso de escritura en $dir"; exit 1; }
ed="$(basename "$jar" _edition.jar | tr '[:lower:]' '[:upper:]')"
printf '%s' "$ed" > "$dir/.fake/state/edition"
echo "fake edition installer: $ed"
JAVA
chmod 755 "$DIR/jvm/jre/bin/java"
echo "fake ids_install: instalado en $DIR"
EOF
chmod 755 "$W/ids/ids_install"
tar -C "$W/ids" -cf "$DEST/iif.12.10.FC15W1.linux-x86_64.tar" .

# --- paquete de licencia falso: zip -> tar -> jar (anidado, como los paquetes reales) -------------
printf 'FAKE-EDITION-JAR\n' > "$W/lic/ee_edition.jar"
printf 'FAKE-EDITION-JAR\n' > "$W/lic/aee_edition.jar"      # la precedencia debe elegir aee sobre ee
tar -C "$W/lic" -cf "$W/lic.tar" .
( cd "$W" && zip -q "$DEST/INFM_LIC_12.10_AEE.zip" lic.tar )
echo "Medios falsos creados en $DEST"
