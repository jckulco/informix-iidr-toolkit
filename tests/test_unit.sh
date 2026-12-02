#!/usr/bin/env bash
# Pruebas unitarias de scripts/lib/common.sh (no requieren root ni Informix).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TOOLKIT_ROOT="$ROOT"
# shellcheck source=../scripts/lib/common.sh
source "$ROOT/scripts/lib/common.sh"

PASS=0; FAIL=0
ok_()   { PASS=$((PASS + 1)); printf '  \033[0;32mPASS\033[0m %s\n' "$1"; }
bad_()  { FAIL=$((FAIL + 1)); printf '  \033[0;31mFAIL\033[0m %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()    { if [[ "$2" == "$3" ]]; then ok_ "$1"; else bad_ "$1" "esperado='$3' obtenido='$2'"; fi; }
yes_()  { if "${@:2}"; then ok_ "$1"; else bad_ "$1" "debía cumplirse: ${*:2}"; fi; }
no_()   { if "${@:2}"; then bad_ "$1" "NO debía cumplirse: ${*:2}"; else ok_ "$1"; fi; }

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
echo "== Unitarias: common.sh"

# --- validadores -------------------------------------------------------------------------
yes_ "valid_ident acepta 'cdcsrc'"            valid_ident cdcsrc
yes_ "valid_ident acepta 'a_1'"               valid_ident a_1
no_  "valid_ident rechaza mayúsculas"         valid_ident CdcSrc
no_  "valid_ident rechaza guion"              valid_ident cdc-src
no_  "valid_ident rechaza inicio numérico"    valid_ident 1abc
no_  "valid_ident rechaza inyección SQL"      valid_ident "x'; drop database y;--"
yes_ "valid_port 9088"                        valid_port 9088
no_  "valid_port 0"                           valid_port 0
no_  "valid_port 70000"                       valid_port 70000
no_  "valid_port texto"                       valid_port abc
yes_ "valid_path /opt/informix"               valid_path /opt/informix
no_  "valid_path con espacio"                 valid_path "/opt/in formix"
no_  "valid_path con ';'"                     valid_path "/opt/x;rm -rf /"
no_  "valid_path relativa"                    valid_path opt/informix
yes_ "valid_addr auto"                        valid_addr auto
yes_ "valid_addr IPv4"                        valid_addr 10.0.0.5
no_  "valid_addr con espacios"                valid_addr "10.0.0.5 evil"
yes_ "valid_osuser informix"                  valid_osuser informix
no_  "valid_osuser con ';'"                   valid_osuser "a;b"

# --- set_onconfig / get_onconfig -----------------------------------------------------------
cat > "$T/onconfig" <<'EOF'
# comentario ROOTSIZE 1
ROOTNAME rootdbs   # root
ROOTSIZE 200000
SBSPACENAME
LOGFILES 6
EOF
set_onconfig ROOTSIZE 1572864 "$T/onconfig"
eq "set_onconfig reemplaza valor"            "$(get_onconfig ROOTSIZE "$T/onconfig")" "1572864"
set_onconfig SBSPACENAME sbspace1 "$T/onconfig"
eq "set_onconfig completa parámetro vacío"    "$(get_onconfig SBSPACENAME "$T/onconfig")" "sbspace1"
set_onconfig NUEVO_PARAM 5 "$T/onconfig"
eq "set_onconfig agrega parámetro faltante"   "$(get_onconfig NUEVO_PARAM "$T/onconfig")" "5"
eq "set_onconfig conserva comentarios"        "$(grep -c '^# comentario ROOTSIZE 1' "$T/onconfig")" "1"
eq "set_onconfig no duplica ROOTSIZE"         "$(grep -c '^ROOTSIZE' "$T/onconfig")" "1"
eq "set_onconfig conserva otras líneas"       "$(get_onconfig LOGFILES "$T/onconfig")" "6"
set_onconfig MSGPATH "/a/b&c|d" "$T/onconfig"
eq "set_onconfig tolera & y | en valores"     "$(get_onconfig MSGPATH "$T/onconfig")" "/a/b&c|d"

# --- apply_extra_onconfig ------------------------------------------------------------------
EXTRA_ONCONFIG="LOGBUFF=128;NETTYPE=onsoctcp,4,200,NET" apply_extra_onconfig "$T/onconfig" >/dev/null
eq "apply_extra_onconfig LOGBUFF"             "$(get_onconfig LOGBUFF "$T/onconfig")" "128"
eq "apply_extra_onconfig NETTYPE"             "$(get_onconfig NETTYPE "$T/onconfig")" "onsoctcp,4,200,NET"

# --- sqlhosts --------------------------------------------------------------------------------
printf 'otro onsoctcp 10.0.0.9 1234\nifxcdc onsoctcp OLD 1\n' > "$T/sqlhosts"
set_sqlhosts_entry "$T/sqlhosts" ifxcdc onsoctcp 10.1.1.1 9088
eq "sqlhosts reemplaza entrada propia"        "$(grep -c '^ifxcdc' "$T/sqlhosts")" "1"
eq "sqlhosts valor nuevo"                     "$(awk '$1=="ifxcdc"{print $3":"$4}' "$T/sqlhosts")" "10.1.1.1:9088"
eq "sqlhosts conserva ajenas"                 "$(grep -c '^otro' "$T/sqlhosts")" "1"

# --- edición / versión ---------------------------------------------------------------------------
eq "edition_suffix 12.10.FC15W1AEE"           "$(edition_suffix 12.10.FC15W1AEE)" "AEE"
eq "edition_suffix 14.10.FC4W1DE"             "$(edition_suffix 14.10.FC4W1DE)" "DE"
eq "edition_suffix 12.10.FC16E (Express)"     "$(edition_suffix 12.10.FC16E)" "E"
eq "edition_suffix sin sufijo"                "$(edition_suffix 12.10.FC15W1)" ""
eq "edition_name AEE"                         "$(edition_name AEE)" "Advanced Enterprise"

# --- aleatorios / credenciales -----------------------------------------------------------------------
r="$(rand_hex 24)"
eq "rand_hex longitud 24"                     "${#r}" "24"
yes_ "rand_hex solo hex"                      bash -c "[[ '$r' =~ ^[0-9a-f]{24}\$ ]]"
no_  "rand_hex distinto en cada llamada"      test "$(rand_hex 24)" = "$(rand_hex 24)"
CREDENTIALS_FILE="$T/cred/credentials"
_cred_set IFX_PASS "abc123"; _cred_set CDC_PASS "xyz"; _cred_set IFX_PASS "nueva"
eq "credenciales: lectura"                    "$(_cred_get IFX_PASS)" "nueva"
eq "credenciales: no duplica clave"           "$(grep -c '^IFX_PASS=' "$CREDENTIALS_FILE")" "1"
eq "credenciales: otra clave intacta"         "$(_cred_get CDC_PASS)" "xyz"
eq "credenciales: modo 600"                   "$(stat -c %a "$CREDENTIALS_FILE")" "600"
eq "credenciales: directorio 700"             "$(stat -c %a "$(dirname "$CREDENTIALS_FILE")")" "700"

# --- red -------------------------------------------------------------------------------------------------
yes_ "detect_host_ip devuelve IPv4"           bash -c "[[ '$(detect_host_ip)' =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\$ ]]"
python3 - <<'PY' &
import socket, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 39123)); s.listen(1); time.sleep(3)
PY
LP=$!; sleep 0.5
yes_ "port_listening detecta un listener"     port_listening 39123
no_  "port_listening puerto libre"            port_listening 39124
kill "$LP" 2>/dev/null; wait "$LP" 2>/dev/null || true

# --- medios ------------------------------------------------------------------------------------------------
MEDIA_DIR="$T/media"; mkdir -p "$MEDIA_DIR"; IDS_MEDIA=""; LIC_MEDIA=""
no_  "detect_ids_media: directorio vacío => falla" detect_ids_media
: > "$MEDIA_DIR/iif.12.10.FC15W1.linux-x86_64.tar"
eq "detect_ids_media: un candidato"           "$(detect_ids_media)" "$MEDIA_DIR/iif.12.10.FC15W1.linux-x86_64.tar"
: > "$MEDIA_DIR/INFM_LIC_12.10_edition.zip"
eq "detect_ids_media: ignora el paquete de licencia" "$(detect_ids_media)" "$MEDIA_DIR/iif.12.10.FC15W1.linux-x86_64.tar"
eq "detect_license_media encuentra la licencia" "$(detect_license_media)" "$MEDIA_DIR/INFM_LIC_12.10_edition.zip"
: > "$MEDIA_DIR/otro.12.10.tar"
detect_ids_media >/dev/null 2>&1; rc=$?
eq "detect_ids_media: ambiguo devuelve 2"     "$rc" "2"
IDS_MEDIA="$MEDIA_DIR/otro.12.10.tar"
eq "detect_ids_media: IDS_MEDIA explícito gana" "$(detect_ids_media)" "$MEDIA_DIR/otro.12.10.tar"
IDS_MEDIA="$MEDIA_DIR/no-existe.tar"
no_  "detect_ids_media: IDS_MEDIA inexistente => falla" detect_ids_media
IDS_MEDIA=""

# --- unpack_nested + pick_edition_jar ----------------------------------------------------------------------------
mkdir -p "$T/n/in"; echo hola > "$T/n/in/ee_edition.jar"; echo hola > "$T/n/in/aee_edition.jar"
tar -C "$T/n/in" -czf "$T/n/inner.tar.gz" .
( cd "$T/n" && zip -q outer.zip inner.tar.gz ) && rm -f "$T/n/inner.tar.gz"; rm -rf "$T/n/in"
unpack_nested "$T/n"
j="$(pick_edition_jar "$T/n")"
eq "unpack_nested + pick_edition_jar: precedencia aee > ee" "$(basename "$j")" "aee_edition.jar"
unpack_nested "$T/n"   # idempotente
eq "unpack_nested idempotente (marcas .done)" "$(find "$T/n" -name '*.done' | wc -l)" "2"

# --- load_config: precedencia y seguridad ----------------------------------------------------------------------------
printf 'SERVERNAME=desdearchivo\nPORT=1111\nSRC_DB=archivo_db\n' > "$T/c.conf"; chmod 600 "$T/c.conf"
out="$( unset SERVERNAME PORT SRC_DB; export TOOLKIT_CONF="$T/c.conf" PORT=2222
        load_config; echo "$SERVERNAME|$PORT|$SRC_DB|$TGT_DB" )"
eq "load_config: archivo < entorno < defaults" "$out" "desdearchivo|2222|archivo_db|cdctgt"
chmod 666 "$T/c.conf"
( export TOOLKIT_CONF="$T/c.conf"; load_config ) >/dev/null 2>&1; rc=$?
no_ "load_config rechaza .conf escribible por otros" test "$rc" -eq 0
chmod 600 "$T/c.conf"

# --- validate_config -------------------------------------------------------------------------------------------------------
v() { ( unset "${CONFIG_VARS[@]}" 2>/dev/null || true; export "$@"; export TOOLKIT_CONF=/nonexistent; load_config; validate_config ) >/dev/null 2>&1; }
yes_ "validate_config: defaults válidos"      v ROLE=both
no_  "validate_config: SERVERNAME con mayúsculas" v SERVERNAME=Ifx
no_  "validate_config: SRC_DB == TGT_DB"      v SRC_DB=x TGT_DB=x
no_  "validate_config: ROLE inválido"         v ROLE=cualquiera
no_  "validate_config: INFORMIXDIR con ';'"   v "INFORMIXDIR=/opt/x;rm -rf /"
no_  "validate_config: EXTRA_ONCONFIG con inyección" v "EXTRA_ONCONFIG=A=1;rm -rf /"
yes_ "validate_config: EXTRA_ONCONFIG válido" v "EXTRA_ONCONFIG=LOGBUFF=128;NETTYPE=onsoctcp,4,200,NET"
no_  "validate_config: tamaño cero"           v ROOT_SIZE_MB=0
no_  "validate_config: LICENSE_MODE inválido" v LICENSE_MODE=quizas
no_  "validate_config: PORT fuera de rango"   v PORT=99999

# --- int_norm / ifx_count (dbaccess real puede devolver "0.0", " 5 " o "5|") ---
eq "int_norm entero"                 "$(int_norm 42)"        "42"
eq "int_norm con decimal .0"         "$(int_norm 0.0)"       "0"
eq "int_norm con espacios"           "$(int_norm '  7 ')"    "7"
eq "int_norm con delimitador"        "$(int_norm '12|')"     "12"
eq "int_norm primera línea"          "$(int_norm $'3\n4')"   "3"
eq "int_norm rechaza texto"          "$(int_norm abc)"       ""
eq "int_norm rechaza vacío"          "$(int_norm '')"        ""

echo
printf 'Unitarias: %s PASS, %s FAIL\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
