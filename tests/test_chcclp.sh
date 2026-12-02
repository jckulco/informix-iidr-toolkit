#!/usr/bin/env bash
# Prueba de scripts/iidr_chcclp_demo.sh con un CHCCLP simulado (tests/fakeiidr). Requiere root.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
S="$ROOT/scripts/iidr_chcclp_demo.sh"
if [[ $EUID -ne 0 ]]; then echo "CHCCLP: se omite (requiere root)."; exit 0; fi

PASS=0; FAIL=0
ok_()  { PASS=$((PASS + 1)); printf '  \033[0;32mPASS\033[0m %s\n' "$1"; }
bad_() { FAIL=$((FAIL + 1)); printf '  \033[0;31mFAIL\033[0m %s\n' "$1"; [[ -n "${2:-}" ]] && printf '       %s\n' "$2"; }
eq()   { if [[ "$2" == "$3" ]]; then ok_ "$1"; else bad_ "$1" "esperado='$3' obtenido='$2'"; fi; }
has()  { if grep -qF -- "$3" <<<"$2"; then ok_ "$1"; else bad_ "$1" "no contiene: $3"; fi; }
hasnt(){ if grep -qF -- "$3" <<<"$2"; then bad_ "$1" "NO debía contener: $3"; else ok_ "$1"; fi; }
no_()  { if "${@:2}"; then bad_ "$1" "debía fallar: ${*:2}"; else ok_ "$1"; fi; }

T="$(mktemp -d /tmp/ifxchcclp-test.XXXXXX)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/as/bin" "$T/cred"; cp "$ROOT"/tests/fakeiidr/bin/* "$T/as/bin/"
export FAKE_IIDR_STATE="$T/state"
printf 'IFX_USER=informix\nIFX_PASS=abc123def456\n' > "$T/cred/credentials"; chmod 600 "$T/cred/credentials"
cat > "$T/toolkit.conf" <<EOC
CREDENTIALS_FILE=$T/cred/credentials
IFX_USER=informix
EOC
chmod 600 "$T/toolkit.conf"
export TOOLKIT_CONF="$T/toolkit.conf" IIDR_AS_PASS='Clave2026'
run() { "$S" "$@" --as-dir "$T/as" 2>&1; }

echo "== CHCCLP: suscripción de prueba con CHCCLP simulado"

out="$(run user --as-user admin2)"; rc=$?
eq  "user: crea el usuario del Access Server"            "$rc" "0"
out="$(run user --as-user admin2)"; rc=$?
eq  "user: falla de forma controlada si ya existe"       "$rc" "1"
has "user: sugiere usar otro nombre"                     "$out" "otro nombre"
out="$(IIDR_AS_PASS='ElijaUnaClave1' run user --as-user otro)"; rc=$?
eq  "contraseña con 1 solo carácter no alfabético: rechazada" "$rc" "1"
has "explica la política de contraseñas"                 "$out" "2 letras y 2 no alfabéticos"
out="$(IIDR_AS_PASS='Cla;ve2026' run user --as-user otro)"; rc=$?
eq  "contraseña con ';' rechazada (rompería CHCCLP)"     "$rc" "1"
out="$(run setup --as-user nadie)"; rc=$?
eq  "setup con usuario inexistente falla"                "$rc" "1"
has "setup informa que no pudo conectar"                 "$out" "No se pudo conectar al Access Server"
out="$(run setup --as-user admin2 --src-port 19999)"; rc=$?
eq  "setup con instancia que no responde falla"          "$rc" "1"
has "setup menciona la instancia en ejecución"           "$out" "instancia en ejecución"
no_ "nombre de suscripción con ';' rechazado"            "$S" setup --sub 'X;drop' --as-dir "$T/as"
no_ "comando desconocido rechazado"                      "$S" explotar --as-dir "$T/as"

rm -rf "$T/state"; run user --as-user admin2 >/dev/null
out="$(run setup)"; rc=$?
eq  "setup: código 0"                                    "$rc" "0"
has "setup: registra el datastore source"                "$out" "Datastore 'ifx_source' registrado"
has "setup: registra el datastore target"                "$out" "Datastore 'ifx_target' registrado"
has "setup: crea la suscripción"                         "$out" "Suscripción 'SUB_DEMO' creada"
has "setup: mapea clientes"                              "$out" "Mapeo informix.clientes creado"
has "setup: mapea pedidos"                               "$out" "Mapeo informix.pedidos creado"
eq  "las conexiones usan el usuario de base de datos"    "$(grep -c ':informix$' "$T/state/conns")" "2"
hasnt "la contraseña de BD no aparece en la salida"      "$out" "abc123def456"
hasnt "la contraseña del Access Server no aparece"       "$out" "Clave2026"
eq  "no quedan scripts temporales con contraseñas"       "$(find /var/tmp -maxdepth 1 -name 'ifxchcclp.*' 2>/dev/null | wc -l)" "0"

out="$(run setup)"; rc=$?
eq  "setup repetido (idempotente): código 0"             "$rc" "0"
has "setup repetido: datastore ya existe"                "$out" "Datastore 'ifx_source' ya existe"
has "setup repetido: suscripción ya existe"              "$out" "La suscripción 'SUB_DEMO' ya existe"
has "setup repetido: mapeo ya existe"                    "$out" "Mapeo informix.clientes ya existe"
eq  "setup repetido no duplica datastores"               "$(grep -c . "$T/state/ds")" "2"
eq  "setup repetido no duplica mapeos"                   "$(grep -c . "$T/state/maps")" "2"

out="$(run refresh)"; rc=$?
eq  "refresh: código 0"                                  "$rc" "0"
eq  "refresh: ambas tablas refrescadas"                  "$(grep -c . "$T/state/refreshed")" "2"
has "refresh: sugiere comparar conteos"                  "$out" "demo_workload.sh counts"

out="$(cd / && run status)"; rc=$?
eq  "status funciona aunque el directorio actual sea otro"  "$rc" "0"
out="$(FAKE_IIDR_USAGE=1 run status)"; rc=$?
eq  "si CHCCLP solo muestra su ayuda de uso, status falla"   "$rc" "1"
has "el error explica que CHCCLP no ejecutó el script"       "$out" "mostró su ayuda de uso"
out="$(run status)"
has "status antes del mirroring: Inactive"               "$out" "Inactive"
has "status: avisa que no hay métricas"                  "$out" "Sin métricas de actividad"
out="$(run start)"; rc=$?
eq  "start: código 0"                                    "$rc" "0"
out="$(run status)"
has "status: Mirror Continuous"                          "$out" "Mirror Continuous"
has "status: mapeos Active"                              "$out" "Active"
has "status: muestra métricas de actividad"              "$out" "Target apply inserts"

# --- Access Server instalado por un usuario que NO es root (caso real): se ejecuta con su, sin que su se trague "-f" ---
if ! id ifxfake >/dev/null 2>&1 && useradd -M -s /bin/bash ifxfake 2>/dev/null; then
  trap 'userdel ifxfake >/dev/null 2>&1; rm -rf "$T"' EXIT
  chmod 755 "$T"; chown -R ifxfake "$T/as"; rm -rf "$T/state"; mkdir -p "$T/state"; chown ifxfake "$T/state"; chmod 755 "$T/state"
  out="$(run user --as-user admin2)"; rc=$?
  eq  "propietario no root: user (dmcreateuser) funciona"   "$rc" "0"
  out="$(run setup)"; rc=$?
  eq  "propietario no root: setup funciona (su conserva -f)" "$rc" "0"
  has "propietario no root: se registran los datastores"     "$out" "Datastore 'ifx_source' registrado"
  out="$(cd / && run status)"; rc=$?
  eq  "propietario no root: status funciona desde otro directorio" "$rc" "0"
  eq  "propietario no root: los scripts temporales no sobran" "$(find /var/tmp -maxdepth 1 -name 'ifxchcclp.*' 2>/dev/null | wc -l)" "0"
else
  echo "  (se omite la prueba con propietario no root: no se pudo crear el usuario de prueba)"
fi

echo
printf 'CHCCLP: %s PASS, %s FAIL\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
