#!/usr/bin/env bash
# Prueba de integración de extremo a extremo con un Informix SIMULADO (tests/fakeifx).
# Requiere root (crea usuarios, archivos en /etc y escucha en un puerto local).
# Todo lo creado se elimina al final con uninstall_informix.sh --all.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$ROOT/scripts"

if [[ $EUID -ne 0 ]]; then echo "Integración: se omite (requiere root)."; exit 0; fi
if id informix >/dev/null 2>&1 || id cdcadm >/dev/null 2>&1; then
  echo "Integración: se omite — ya existe el usuario 'informix' o 'cdcadm' en este sistema (no se tocará)."; exit 0
fi

PASS=0; FAIL=0
ok_()  { PASS=$((PASS + 1)); printf '  \033[0;32mPASS\033[0m %s\n' "$1"; }
bad_() { FAIL=$((FAIL + 1)); printf '  \033[0;31mFAIL\033[0m %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok_ "$1"; else bad_ "$1" "esperado='$3' obtenido='$2'"; fi; }
has()  { if grep -qF -- "$3" <<<"$2"; then ok_ "$1"; else bad_ "$1" "no contiene: $3"; fi; }
hasnt(){ if grep -qF -- "$3" <<<"$2"; then bad_ "$1" "NO debía contener: $3"; else ok_ "$1"; fi; }
yes_() { if "${@:2}"; then ok_ "$1"; else bad_ "$1" "falló: ${*:2}"; fi; }
no_()  { if "${@:2}"; then bad_ "$1" "debía fallar: ${*:2}"; else ok_ "$1"; fi; }

T=/tmp/ifxtk-test
rm -rf "$T"; mkdir -p "$T"
cleanup() {
  # red de seguridad si la prueba aborta antes del uninstall
  su -s /bin/bash - informix -c 'onmode -ky' >/dev/null 2>&1 || true
  pkill -f "fakeifx.py _listen" 2>/dev/null || true
  id informix >/dev/null 2>&1 && userdel -r informix >/dev/null 2>&1
  id cdcadm   >/dev/null 2>&1 && userdel -r cdcadm   >/dev/null 2>&1
  getent group informix >/dev/null && groupdel informix 2>/dev/null
  rm -rf /etc/systemd/system/informix.service /usr/local/libexec/informix-toolkit /etc/profile.d/informix.sh \
         /var/log/informix-toolkit "$T"
}
trap cleanup EXIT

CONF="$T/toolkit.conf"
cat > "$CONF" <<EOF
MEDIA_DIR=$T/media
STAGE_DIR=$T/stage
INFORMIXDIR=$T/informix
DATA_DIR=$T/data
IFX_HOME=$T/home-informix
CREDENTIALS_FILE=$T/cred/credentials
SERVERNAME=ifxtest
SERVERNUM=7
PORT=19088
LISTEN_ADDR=127.0.0.1
SKIP_PACKAGES=yes
TUNE_OS=no
ROOT_SIZE_MB=64
DATA_SIZE_MB=64
SBSPACE_SIZE_MB=64
TEMP_SIZE_MB=64
LOGFILES=8
LOGSIZE_MB=1
PHYSFILE_MB=2
EXTRA_ONCONFIG='LOGBUFF=128;NETTYPE=onsoctcp,2,50,NET'
ROLE=both
SRC_DB=cdcsrc
TGT_DB=cdctgt
CDC_USER=cdcadm
EXPECTED_EDITION=AEE
LICENSE_MODE=required
EOF
chmod 600 "$CONF"
export TOOLKIT_CONF="$CONF"
mkdir -p "$T/media"
LOGDIR=/var/log/informix-toolkit

echo "== Integración: instalación con Informix simulado"

# --- 0. plan y negativos previos a cualquier cambio ------------------------------------------------
out="$("$S/install_informix_1210.sh" --plan 2>&1)"; rc=$?
eq  "--plan sale con 0 sin medios"                     "$rc" "0"
has "--plan informa medio no encontrado"                "$out" "NO ENCONTRADO"
has "--plan muestra el rol"                             "$out" "Rol IIDR:"

out="$("$S/install_informix_1210.sh" --yes 2>&1)"; rc=$?
no_ "sin medios la instalación falla"                   test "$rc" -eq 0
has "mensaje claro de medio ausente"                    "$out" "No se encontró el medio de instalación"
no_ "no se creó el usuario antes del preflight"         id informix

bash "$ROOT/tests/fakeifx/build_fake_media.sh" "$T/media" >/dev/null
out="$("$S/install_informix_1210.sh" --plan 2>&1)"
has "--plan detecta el medio del servidor"              "$out" "iif.12.10.FC15W1.linux-x86_64.tar"
has "--plan detecta el paquete de licencia"             "$out" "INFM_LIC_12.10_AEE.zip"

# --- 1. instalación completa --------------------------------------------------------------------------
# root con umask 077 (servidores endurecidos): el toolkit no debe crear nada ilegible para el usuario del motor
( umask 077; "$S/install_informix_1210.sh" --yes > "$T/install1.out" 2>&1 ); rc=$?
eq "instalación completa: código de salida 0"           "$rc" "0"
[[ $rc -ne 0 ]] && sed 's/^/    | /' "$T/install1.out" | tail -40
I="$T/informix"; D="$T/data"; ST="$I/.fake/state"

eq "oninit setuid root (6755)"                          "$(stat -c %a "$I/bin/oninit")" "6755"
eq "oninit propietario root:informix"                   "$(stat -c %U:%G "$I/bin/oninit")" "root:informix"
eq "INFORMIXDIR modo 755"                               "$(stat -c %a "$I")" "755"
eq "INFORMIXDIR/etc sin escritura de grupo/otros"       "$(stat -c %a "$I/etc" | cut -c2-3 | tr -d '57')" ""
eq "onconfig modo 660"                                  "$(stat -c %a "$I/etc/onconfig.ifxtest")" "660"
eq "chunk raíz modo 660 informix"                       "$(stat -c %a:%U "$D/rootdbs.000")" "660:informix"
eq "directorio de archive modo 700"                     "$(stat -c %a "$D/backup")" "700"

C="$I/etc/onconfig.ifxtest"
eq "onconfig ROOTSIZE en KB"                            "$(awk '$1=="ROOTSIZE"{print $2}' "$C")" "65536"
eq "onconfig DBSERVERNAME"                              "$(awk '$1=="DBSERVERNAME"{print $2}' "$C")" "ifxtest"
eq "onconfig SERVERNUM"                                 "$(awk '$1=="SERVERNUM"{print $2}' "$C")" "7"
eq "onconfig LOGSIZE en KB"                             "$(awk '$1=="LOGSIZE"{print $2}' "$C")" "1024"
eq "onconfig PHYSFILE en KB"                            "$(awk '$1=="PHYSFILE"{print $2}' "$C")" "2048"
eq "onconfig SBSPACENAME (onmode -wf)"                  "$(awk '$1=="SBSPACENAME"{print $2}' "$C")" "sbspace1"
eq "onconfig DBSPACETEMP (onmode -wf)"                  "$(awk '$1=="DBSPACETEMP"{print $2}' "$C")" "tempdbs1"
eq "onconfig EXTRA_ONCONFIG LOGBUFF"                    "$(awk '$1=="LOGBUFF"{print $2}' "$C")" "128"
eq "onconfig EXTRA_ONCONFIG NETTYPE"                    "$(awk '$1=="NETTYPE"{print $2}' "$C")" "onsoctcp,2,50,NET"
eq "onconfig ALARMPROGRAM corregido"                    "$(awk '$1=="ALARMPROGRAM"{print $2}' "$C")" "$I/etc/alarmprogram.sh"
eq "BACKUPLOGS=Y en alarmprogram.sh"                    "$(grep -c '^BACKUPLOGS=Y' "$I/etc/alarmprogram.sh")" "1"
eq "sqlhosts"                                           "$(awk '$1=="ifxtest"{print $2":"$3":"$4}' "$I/etc/sqlhosts")" "onsoctcp:127.0.0.1:19088"

eq "marca de inicialización"                            "$(test -f "$I/etc/.toolkit_initialized" && echo si)" "si"
eq "licencia aplicada: elige aee sobre ee (paquete anidado zip>tar)" "$(cat "$ST/edition")" "AEE"
eq "marca de licencia creada"                           "$(ls "$I"/etc/.toolkit_license_aee_edition.jar_* 2>/dev/null | wc -l)" "1"
has "onstat -V refleja la edición"                      "$(su -s /bin/bash - informix -c 'onstat -V')" "12.10.FC15W1AEE"

eq "espacios creados"                                   "$(sort "$ST/spaces" | tr '\n' ' ')" "datadbs1 rootdbs sbspace1 tempdbs1 "
eq "bases creadas"                                      "$(grep -E '^(cdcsrc|cdctgt|syscdcv1)$' "$ST/dbs" | sort | tr '\n' ' ')" "cdcsrc cdctgt syscdcv1 "
eq "archive nivel 0 generado"                           "$(ls "$D"/backup/*_L0 2>/dev/null | wc -l)" "1"
eq "GRANT DBA a CDC_USER en source"                     "$(grep -c '^cdcsrc cdcadm$' "$ST/grants")" "1"
eq "GRANT DBA a CDC_USER en target"                     "$(grep -c '^cdctgt cdcadm$' "$ST/grants")" "1"
eq "GRANT DBA a CDC_USER en syscdcv1"                   "$(grep -c '^syscdcv1 cdcadm$' "$ST/grants")" "1"
eq "full-row logging en clientes"                       "$(grep -c '^cdcsrc:informix.clientes 1$' "$ST/frl.log")" "1"
eq "full-row logging en pedidos"                        "$(grep -c '^cdcsrc:informix.pedidos 1$' "$ST/frl.log")" "1"
eq "semilla en source (clientes)"                       "$(cat "$ST/cnt_cdcsrc_clientes")" "3"
eq "target sin semilla"                                 "$(cat "$ST/cnt_cdctgt_clientes" 2>/dev/null || echo 0)" "0"

eq "usuario del motor creado"                           "$(id -un informix 2>/dev/null)" "informix"
eq "usuario IIDR creado en el grupo informix"           "$(id -gn cdcadm 2>/dev/null)" "informix"
eq "home del usuario personalizado"                     "$(getent passwd informix | cut -d: -f6)" "$T/home-informix"
eq "credenciales: modo 600"                             "$(stat -c %a "$T/cred/credentials")" "600"
yes_ "credenciales: contraseñas aleatorias de 24 hex"   grep -qE '^IFX_PASS=[0-9a-f]{24}$' "$T/cred/credentials"
yes_ "credenciales: CDC_PASS distinta de IFX_PASS"      test "$(grep '^IFX_PASS=' "$T/cred/credentials" | cut -d= -f2)" != "$(grep '^CDC_PASS=' "$T/cred/credentials" | cut -d= -f2)"
IFXP="$(grep '^IFX_PASS=' "$T/cred/credentials" | cut -d= -f2)"
CDCP="$(grep '^CDC_PASS=' "$T/cred/credentials" | cut -d= -f2)"
LOGS="$(cat "$LOGDIR"/install_*.log)"
hasnt "la bitácora NO contiene la contraseña del motor" "$LOGS" "$IFXP"
hasnt "la bitácora NO contiene la contraseña IIDR"      "$LOGS" "$CDCP"
hasnt "la bitácora no tiene códigos ANSI"               "$LOGS" $'\033['
eq "bitácora modo 600"                                  "$(stat -c %a "$(ls "$LOGDIR"/install_*.log | head -1)")" "600"
yes_ "el entorno del usuario se carga (.informix_env)"  grep -q 'INFORMIXSERVER=ifxtest' "$T/home-informix/.informix_env"
yes_ "perfil global creado"                             grep -q 'INFORMIXSERVER=ifxtest' /etc/profile.d/informix.sh
yes_ "unidad systemd generada"                          grep -q 'ExecStart=/usr/local/libexec/informix-toolkit/ifx_service.sh start' /etc/systemd/system/informix.service
eq   "libexec accesible por el motor (755)"             "$(stat -c %a /usr/local/libexec/informix-toolkit)" "755"
yes_ "informix puede ejecutar el envoltorio de servicio" su -s /bin/bash - informix -c 'test -x /usr/local/libexec/informix-toolkit/ifx_service.sh'
eq   "perfil global legible (644)"                      "$(stat -c %a /etc/profile.d/informix.sh)" "644"
yes_ "envoltorio de servicio es ejecutable"             test -x /usr/local/libexec/informix-toolkit/ifx_service.sh
yes_ "área temporal eliminada"                          test ! -e "$T/stage"
has  "la instalación ejecutó la verificación"           "$(cat "$T/install1.out")" "FAIL: 0"
eq   "el listener simulado responde en el puerto"       "$(bash -c 'exec 3<>/dev/tcp/127.0.0.1/19088 && echo si' 2>/dev/null)" "si"

# --- 2. wrapper de servicio -----------------------------------------------------------------------------------
yes_ "ifx_service.sh start es idempotente con motor activo" su -s /bin/bash - informix -c '/usr/local/libexec/informix-toolkit/ifx_service.sh start'

# --- 3. idempotencia ---------------------------------------------------------------------------------------------
before_init="$(stat -c %Y "$I/etc/.toolkit_initialized")"
"$S/install_informix_1210.sh" --yes > "$T/install2.out" 2>&1; rc=$?
eq "segunda ejecución: código 0"                        "$rc" "0"
has "segunda ejecución: Informix ya instalado"          "$(cat "$T/install2.out")" "Informix ya instalado"
has "segunda ejecución: motor ya On-Line"               "$(cat "$T/install2.out")" "ya está On-Line"
has "segunda ejecución: licencia ya aplicada"           "$(cat "$T/install2.out")" "ya fue aplicada"
eq "segunda ejecución no reinicializa"                  "$(stat -c %Y "$I/etc/.toolkit_initialized")" "$before_init"
eq "no recrea la base source"                           "$(grep -c 'CREATE DATABASE cdcsrc' "$ST/sql.log")" "1"
eq "no vuelve a sembrar clientes"                       "$(cat "$ST/cnt_cdcsrc_clientes")" "3"
eq "la contraseña no cambia entre ejecuciones"          "$(grep '^IFX_PASS=' "$T/cred/credentials" | cut -d= -f2)" "$IFXP"

# --- 4. verificación (verde y rojo) -------------------------------------------------------------------------------
out="$("$S/verify_cdc_readiness.sh" 2>&1)"; rc=$?
eq  "verify: sin fallos"                                "$rc" "0"
has "verify: syscdcv1"                                  "$out" "Base syscdcv1 existe"
has "verify: logging en source"                         "$out" "Logging de transacciones activo"
has "verify: DBA del usuario IIDR"                      "$out" "Usuario 'cdcadm' tiene DBA"
has "verify: edición esperada"                          "$out" "Coincide con EXPECTED_EDITION=AEE"
out="$("$S/verify_cdc_readiness.sh" --role source 2>&1)"
hasnt "verify --role source no revisa el target"        "$out" "cdctgt"
chmod 755 "$I/bin/oninit"
out="$("$S/verify_cdc_readiness.sh" 2>&1)"; rc=$?
eq  "verify detecta oninit sin setuid: código 1"        "$rc" "1"
has "verify explica el fallo de oninit"                 "$out" "oninit con"
chmod 6755 "$I/bin/oninit"
sed -i 's/^SBSPACENAME .*/SBSPACENAME/' "$C"
out="$("$S/verify_cdc_readiness.sh" 2>&1)"; rc=$?
eq  "verify detecta SBSPACENAME vacío: código 1"        "$rc" "1"
sed -i 's/^SBSPACENAME.*/SBSPACENAME sbspace1/' "$C"

# --- 4b. archive: directorio con modo 770 exigido por ontape de 12.10 ----------------------------------------------------
rm -f "$D"/backup/*_L0; printf 770 > "$ST/ontape_mode"; chmod 700 "$D/backup"
out="$("$S/configure_cdc.sh" 2>&1)"; rc=$?
eq  "archive 12.10: configure_cdc termina con 0"        "$rc" "0"
has "archive 12.10: detecta el rechazo y reintenta"     "$out" "reintentando con modo 770"
hasnt "archive 12.10: el reintento exitoso no avisa de fallo" "$out" "ontape nivel 0 falló"
eq  "archive 12.10: directorio quedó en 770"            "$(stat -c %a "$D/backup")" "770"
eq  "archive 12.10: archive nivel 0 generado"           "$(ls "$D"/backup/*_L0 2>/dev/null | wc -l)" "1"
rm -f "$ST/ontape_mode"; chmod 700 "$D/backup"

# --- 5. carga de demostración ---------------------------------------------------------------------------------------------
out="$("$S/demo_workload.sh" counts 2>&1)"
has "counts: source con semilla"                        "$out" "clientes=3"
has "counts: target presente"                           "$out" "TARGET"
"$S/demo_workload.sh" initial-load >/dev/null 2>&1; rc=$?
eq  "initial-load: código 0"                            "$rc" "0"
eq  "initial-load: clientes (3 + 1000)"                 "$(cat "$ST/cnt_cdcsrc_clientes")" "1003"
eq  "initial-load: pedidos (3 + 2000)"                  "$(cat "$ST/cnt_cdcsrc_pedidos")" "2003"
"$S/demo_workload.sh" update-pedidos 5 >/dev/null 2>&1; eq "update-pedidos: código 0" "$?" "0"
yes_ "update-pedidos emitió 5 UPDATE"                   test "$(grep -c '^\[cdcsrc\] UPDATE pedidos SET estado' "$ST/sql.log")" -eq 5
"$S/demo_workload.sh" delete-pedidos 7 >/dev/null 2>&1; eq "delete-pedidos: código 0" "$?" "0"
eq  "delete-pedidos: 7 menos"                           "$(cat "$ST/cnt_cdcsrc_pedidos")" "1996"
yes_ "delete-pedidos usa DELETE por fila (no TRUNCATE)" test "$(grep -c '^\[cdcsrc\] DELETE FROM pedidos WHERE pedido_id' "$ST/sql.log")" -eq 7
hasnt "nunca se emite TRUNCATE"                         "$(cat "$ST/sql.log")" "TRUNCATE"
"$S/demo_workload.sh" insert-pedidos 4 >/dev/null 2>&1; eq "insert-pedidos: 4 más" "$(cat "$ST/cnt_cdcsrc_pedidos")" "2000"
no_ "insert-clientes rechaza argumento no numérico"     "$S/demo_workload.sh" insert-clientes abc
no_ "comando desconocido falla"                         "$S/demo_workload.sh" explotar
"$S/demo_workload.sh" delete-all --yes >/dev/null 2>&1; eq "delete-all --yes: código 0" "$?" "0"
eq  "delete-all vacía clientes"                         "$(cat "$ST/cnt_cdcsrc_clientes")" "0"
eq  "delete-all vacía pedidos"                          "$(cat "$ST/cnt_cdcsrc_pedidos")" "0"
no_ "delete-all sin --yes ni TTY no borra"              bash -c "'$S/demo_workload.sh' insert-clientes 2 >/dev/null 2>&1; '$S/demo_workload.sh' delete-all </dev/null >/dev/null 2>&1 && [ \"\$(cat '$ST/cnt_cdcsrc_clientes')\" = 0 ]"
eq  "delete-all cancelado conserva datos"               "$(cat "$ST/cnt_cdcsrc_clientes")" "2"

# --- 6. full-row logging manual ------------------------------------------------------------------------------------------
"$S/configure_cdc.sh" --fullrowlogging off cdcsrc:informix.clientes >/dev/null 2>&1; eq "fullrowlogging off: código 0" "$?" "0"
eq  "fullrowlogging off registrado"                     "$(tail -1 "$ST/frl.log")" "cdcsrc:informix.clientes 0"
"$S/configure_cdc.sh" --fullrowlogging on  cdcsrc:informix.clientes >/dev/null 2>&1
eq  "fullrowlogging on registrado"                      "$(tail -1 "$ST/frl.log")" "cdcsrc:informix.clientes 1"
no_ "fullrowlogging rechaza nombre con inyección"       "$S/configure_cdc.sh" --fullrowlogging on "x:y.z'); DROP DATABASE a;--"
no_ "fullrowlogging exige tablas"                       "$S/configure_cdc.sh" --fullrowlogging on

# --- 7. información para IIDR ---------------------------------------------------------------------------------------------
out="$("$S/iidr_connection_info.sh" --test 2>&1)"; rc=$?
eq  "iidr_connection_info --test: código 0"             "$rc" "0"
has "URL JDBC del source"                               "$out" "jdbc:informix-sqli://127.0.0.1:19088/cdcsrc:INFORMIXSERVER=ifxtest"
has "URL JDBC del target"                               "$out" "jdbc:informix-sqli://127.0.0.1:19088/cdctgt:INFORMIXSERVER=ifxtest"
has "prueba de acceso a syscdcv1"                       "$out" "Acceso SQL a 'syscdcv1'"
hasnt "no imprime la contraseña por defecto"            "$out" "$CDCP"
has "advierte escucha en loopback"                      "$out" "solo en loopback"
out="$("$S/iidr_connection_info.sh" --show-password 2>&1)"
has "--show-password muestra la contraseña IIDR"        "$out" "$CDCP"
out="$("$S/iidr_connection_info.sh" --env --host 10.9.8.7 2>&1)"
has "--env respeta --host"                              "$out" "INFORMIX_HOST=10.9.8.7"
hasnt "--env no incluye contraseñas"                    "$out" "$CDCP"

# --- 8. reinicio del motor y protección contra reinicialización destructiva -------------------------------------------------
su -s /bin/bash - informix -c 'onmode -ky' >/dev/null 2>&1
"$S/install_informix_1210.sh" --force-reinit </dev/null > "$T/install3.out" 2>&1; rc=$?
no_ "--force-reinit sin confirmación aborta"            test "$rc" -eq 0
has "--force-reinit explica la necesidad de --yes"      "$(cat "$T/install3.out")" "Use --yes"
eq  "los datos sobreviven al intento de reinit"         "$(cat "$ST/cnt_cdcsrc_clientes")" "2"
"$S/install_informix_1210.sh" --yes > "$T/install4.out" 2>&1; rc=$?
eq  "reinicio normal tras apagado: código 0"            "$rc" "0"
has "reinicio usa oninit -y (sin -i)"                   "$(cat "$T/install4.out")" "arranque normal"
eq  "el reinicio conserva las bases"                    "$(grep -c '^cdcsrc$' "$ST/dbs")" "1"
eq  "el reinicio conserva los datos"                    "$(cat "$ST/cnt_cdcsrc_clientes")" "2"

# --- 9. licencia standalone ---------------------------------------------------------------------------------------------------
out="$("$S/apply_license.sh" --yes 2>&1)"; rc=$?
eq  "apply_license repetida: código 0"                  "$rc" "0"
has "apply_license detecta licencia ya aplicada"        "$out" "ya fue aplicada"
out="$("$S/apply_license.sh" --yes --force 2>&1)"; rc=$?
eq  "apply_license --force: código 0"                   "$rc" "0"
has "apply_license --force detiene y reinicia el motor" "$out" "Reiniciando el motor"
yes_ "motor On-Line tras reaplicar licencia"            su -s /bin/bash - informix -c 'onstat - >/dev/null 2>&1; [ $? = 5 ]'
out="$(EXPECTED_EDITION=EE "$S/apply_license.sh" --yes --mode required 2>&1)"; rc=$?
no_ "apply_license required con edición distinta falla" test "$rc" -eq 0
has "apply_license explica la diferencia de edición"    "$out" "distinta de EXPECTED_EDITION"
out="$("$S/apply_license.sh" --mode skip 2>&1)"
has "apply_license --mode skip"                         "$out" "no se aplica licencia"

# --- 9b. verificador autónomo de prerrequisitos (check_ifx_prereqs.sh) ---------------------------------------------------
P="$S/check_ifx_prereqs.sh"
PA=(--informixdir "$I" --server ifxtest --onconfig onconfig.ifxtest --user informix --no-color)
out="$("$P" "${PA[@]}" --db cdcsrc --db cdctgt --cdc-user cdcadm 2>&1)"; rc=$?
eq  "prereqs: servidor correcto sale con 0"             "$rc" "0"
has "prereqs: reconoce la versión"                      "$out" "12.10.FC15W1AEE"
has "prereqs: motor On-Line"                            "$out" "Motor On-Line"
has "prereqs: oninit setuid"                            "$out" "oninit setuid root"
has "prereqs: sqlhosts TCP"                             "$out" "sqlhosts: ifxtest onsoctcp"
has "prereqs: SBSPACENAME es sbspace"                   "$out" "SBSPACENAME=sbspace1 (existe y es sbspace)"
has "prereqs: DBSPACETEMP válido"                       "$out" "DBSPACETEMP=tempdbs1"
has "prereqs: syscdcv1 con rutinas"                     "$out" "syscdcv1 expone 7 rutinas"
has "prereqs: logging en la base"                       "$out" "Logging de transacciones activo"
has "prereqs: DBA del usuario CDC"                      "$out" "Usuario 'cdcadm' tiene DBA en 'cdcsrc'"
has "prereqs: advierte loopback"                        "$out" "Escucha solo en loopback"
has "prereqs: veredicto SOURCE"                         "$out" "SOURCE"
has "prereqs: veredicto TARGET"                         "$out" "TARGET"
hasnt "prereqs: sin FAIL en el servidor sano"           "$out" "[FAIL]"
before="$(find "$I" "$D" -type f -newer "$T/install1.out" 2>/dev/null | sort | md5sum)"

# autodetección sin variables de entorno (perfil global de Informix)
out="$(env -i PATH=/usr/bin:/bin "$P" --no-color --role source 2>&1)"; rc=$?
eq  "prereqs: autodetecta el entorno (perfil global)"   "$rc" "0"
has "prereqs: autodetección encontró el servidor"       "$out" "servidor 'ifxtest'"
has "prereqs: sin --db lista bases de usuario"          "$out" "Bases de usuario encontradas"

# --strict convierte WARN en código 2
"$P" "${PA[@]}" --db cdcsrc --cdc-user cdcadm --strict >/dev/null 2>&1; rc=$?
eq  "prereqs: --strict con advertencias sale con 2"     "$rc" "2"

# negativos: oninit sin setuid
chmod 755 "$I/bin/oninit"
out="$("$P" "${PA[@]}" --db cdcsrc --cdc-user cdcadm 2>&1)"; rc=$?
eq  "prereqs: oninit sin setuid => código 1"            "$rc" "1"
has "prereqs: reporta oninit incorrecto"                "$out" "oninit con root:informix modo 755"
has "prereqs: indica cómo corregir oninit"              "$out" "chmod 6755"
has "prereqs: veredicto NO APTO"                        "$out" "NO APTO"
chmod 6755 "$I/bin/oninit"

# negativos: sin SBSPACENAME => FAIL en source, solo WARN en target
cp -p "$I/etc/onconfig.ifxtest" "$T/onconfig.bak"
sed -i 's/^SBSPACENAME.*/SBSPACENAME/' "$I/etc/onconfig.ifxtest"
out="$("$P" "${PA[@]}" --role source 2>&1)"; rc=$?
eq  "prereqs: source sin SBSPACENAME => código 1"       "$rc" "1"
has "prereqs: reporta SBSPACENAME vacío"                "$out" "SBSPACENAME vacío"
out="$("$P" "${PA[@]}" --role target 2>&1)"; rc=$?
eq  "prereqs: target sin SBSPACENAME => solo advertencia (0)" "$rc" "0"
has "prereqs: target APTO CON ADVERTENCIAS"             "$out" "APTO CON ADVERTENCIAS"
out="$("$P" "${PA[@]}" 2>&1)"
has "prereqs: both muestra severidad por rol"           "$out" "(source: FAIL / target: WARN)"
cp -p "$T/onconfig.bak" "$I/etc/onconfig.ifxtest"

# valores del onconfig con espacios al final (caso real) no deben dar falsos FAIL
cp -p "$I/etc/onconfig.ifxtest" "$T/onconfig.bak"
sed -i -E 's/^(SBSPACENAME|DBSPACETEMP)[[:space:]]+(\S+)$/\1 \2          /' "$I/etc/onconfig.ifxtest"
out="$("$P" "${PA[@]}" --role source 2>&1)"; rc=$?
has "prereqs: SBSPACENAME con espacios finales se lee bien" "$out" "SBSPACENAME=sbspace1 (existe y es sbspace)"
has "prereqs: DBSPACETEMP con espacios finales se lee bien" "$out" "DBSPACETEMP=tempdbs1 (dbspaces temporales"
cp -p "$T/onconfig.bak" "$I/etc/onconfig.ifxtest"

# negativos: usuario sin DBA, base inexistente, argumentos inválidos
out="$("$P" "${PA[@]}" --db cdcsrc --cdc-user nadie 2>&1)"; rc=$?
eq  "prereqs: usuario sin DBA => código 1"              "$rc" "1"
has "prereqs: indica GRANT DBA"                         "$out" "GRANT DBA TO nadie"
out="$("$P" "${PA[@]}" --db noexiste 2>&1)"; rc=$?
eq  "prereqs: base inexistente => código 1"             "$rc" "1"
has "prereqs: reporta base inexistente"                 "$out" "La base 'noexiste' no existe"
out="$("$P" "${PA[@]}" --db 'x;DROP' 2>&1)"; rc=$?
eq  "prereqs: nombre de base inválido => código 64"     "$rc" "64"
out="$("$P" --role nada 2>&1)"; rc=$?
eq  "prereqs: rol inválido => código 64"                "$rc" "64"
has "prereqs: --help documenta --db"                    "$("$P" --help)" "--db BASE"

# solo lectura: no modificó ningún archivo ni dejó temporales
after="$(find "$I" "$D" -type f -newer "$T/install1.out" 2>/dev/null | sort | md5sum)"
yes_ "prereqs: no modificó archivos (solo lectura)"     test "$before" = "$after"
eq   "prereqs: no deja temporales"                      "$(ls -d /tmp/ifxprereq.* 2>/dev/null | wc -l)" "0"

# --- 10. desinstalación ------------------------------------------------------------------------------------------------------------
out="$("$S/uninstall_informix.sh" --all </dev/null 2>&1)"; rc=$?
no_ "uninstall --all sin confirmación aborta"           test "$rc" -eq 0
yes_ "uninstall abortado no borró datos"                test -d "$D"
"$S/uninstall_informix.sh" --all --yes > "$T/uninstall.out" 2>&1; rc=$?
eq  "uninstall --all --yes: código 0"                   "$rc" "0"
yes_ "INFORMIXDIR eliminado"                            test ! -e "$I"
yes_ "DATA_DIR eliminado"                               test ! -e "$D"
no_  "usuario informix eliminado"                       id informix
no_  "usuario cdcadm eliminado"                         id cdcadm
yes_ "unidad systemd eliminada"                         test ! -e /etc/systemd/system/informix.service
yes_ "perfil global eliminado"                          test ! -e /etc/profile.d/informix.sh
yes_ "credenciales eliminadas"                          test ! -e "$T/cred/credentials"
eq   "el listener simulado ya no responde"              "$(bash -c 'exec 3<>/dev/tcp/127.0.0.1/19088 && echo si' 2>/dev/null || echo no)" "no"

echo
printf 'Integración: %s PASS, %s FAIL\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
