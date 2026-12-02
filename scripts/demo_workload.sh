#!/usr/bin/env bash
# =============================================================================
# demo_workload.sh
#
# Genera carga DML (INSERT / UPDATE / DELETE) sobre la BD SOURCE (tablas clientes
# y pedidos) para demostrar y validar la replicación con IIDR, y compara conteos
# entre source y target cuando ambas bases están en este servidor.
#
# Uso:
#   sudo ./scripts/demo_workload.sh                      # menú interactivo
#   sudo ./scripts/demo_workload.sh COMANDO [N]          # no interactivo
#
# Comandos:
#   initial-load            1000 clientes + 2000 pedidos (carga base para el refresh)
#   insert-clientes N       N clientes nuevos (una transacción)
#   insert-pedidos N        N pedidos sobre clientes existentes
#   update-pedidos N        N actualizaciones de estado/fecha_update
#   delete-pedidos N        Borra N pedidos aleatorios (DELETE, no TRUNCATE)
#   delete-all              Borra todo (pide confirmación; DELETE fila a fila)
#   trickle SEG [INTERVALO] Mezcla continua de I/U/D durante SEG segundos (defecto intervalo 2)
#   counts                  Conteos en source y target y diferencia
#   tail                    Últimos 10 pedidos del source
#
# Opciones:
#   --config ARCHIVO   Archivo de configuración
#   --db BASE          Base source (defecto: SRC_DB)
#   --target-db BASE   Base target para 'counts' (defecto: TGT_DB)
#   -y, --yes          No pedir confirmación en delete-all
#   -h, --help         Esta ayuda
#
# Por qué DELETE y no TRUNCATE: IIDR captura las operaciones fila a fila del log;
# TRUNCATE no genera eventos de borrado por fila y rompe la demostración.
# =============================================================================
set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

usage() { sed -n '2,/^# ====/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' | sed '$d'; }

CLI_DB=""; CLI_TDB=""; CLI_YES=""; CMD=""; ARG1=""; ARG2=""
while (( $# )); do
  case "$1" in
    --config)    [[ $# -ge 2 ]] || die "--config requiere un valor"; export TOOLKIT_CONF="$2"; shift 2 ;;
    --db)        [[ $# -ge 2 ]] || die "--db requiere un valor"; CLI_DB="$2"; shift 2 ;;
    --target-db) [[ $# -ge 2 ]] || die "--target-db requiere un valor"; CLI_TDB="$2"; shift 2 ;;
    -y|--yes)    CLI_YES=yes; shift ;;
    -h|--help)   usage; exit 0 ;;
    -*)          die "Opción desconocida: $1 (use --help)" ;;
    *) if   [[ -z "$CMD"  ]]; then CMD="$1"
       elif [[ -z "$ARG1" ]]; then ARG1="$1"
       elif [[ -z "$ARG2" ]]; then ARG2="$1"
       else die "Demasiados argumentos."; fi
       shift ;;
  esac
done

load_config
[[ -z "$CLI_DB"  ]] || SRC_DB="$CLI_DB"
[[ -z "$CLI_TDB" ]] || TGT_DB="$CLI_TDB"
[[ -z "$CLI_YES" ]] || ASSUME_YES=yes
validate_config
export_config
if [[ $EUID -ne 0 && "$(id -un)" != "$IFX_USER" ]]; then die "Ejecute como root o como '$IFX_USER'."; fi
is_online || die "El motor Informix no está On-Line."
db_exists "$SRC_DB" || die "La base source '$SRC_DB' no existe (¿ejecutó configure_cdc.sh con rol source/both?)."

SEED="$(date +%s%N)"

# --- generadores de SQL (awk; Informix no tiene generate_series) -----------------------------
AWK_COMMON='
function pick(arr, n) { return arr[int(rand() * n) + 1] }
function letters(n,   s, k) { s = ""; for (k = 0; k < n; k++) s = s substr("ABCDEFGHIJKLMNOPQRSTUVWXYZ", int(rand() * 26) + 1, 1); return s }
'

gen_clientes() {  # N
  awk -v n="$1" -v seed="$SEED" "$AWK_COMMON"'
    BEGIN {
      srand(seed); q = "\047"
      nn = split("Carlos,Maria,Juan,Ana,Luis,Laura,Pedro,Sofia,Jorge,Isabel,Miguel,Claudia,Roberto,Veronica,Andres,Patricia,Fernando,Gabriela,Ricardo,Alejandra", NM, ",")
      na = split("Garcia,Martinez,Lopez,Gonzalez,Rodriguez,Hernandez,Perez,Sanchez,Ramirez,Torres,Flores,Rivera,Morales,Jimenez,Castillo,Ortiz,Reyes,Mendoza,Cruz,Vargas", AP, ",")
      nc = split("Mexico,Guadalajara,Monterrey,Puebla,Tijuana,Leon,Juarez,Zapopan,Merida,San Luis Potosi,Aguascalientes,Hermosillo,Saltillo,Mexicali,Culiacan", CI, ",")
      print "BEGIN WORK;"
      for (i = 1; i <= n; i++) {
        a = pick(NM, nn); b = pick(AP, na); c = pick(CI, nc)
        rfc = letters(4) sprintf("%02d%02d%02d", 60 + int(rand() * 40), 1 + int(rand() * 12), 1 + int(rand() * 28)) letters(3)
        printf "INSERT INTO clientes (nombre,apellido,email,telefono,ciudad,rfc,activo) VALUES (%s%s%s,%s%s%s,%s%s.%s%d@demo.local%s,%s55%08d%s,%s%s%s,%s%s%s,%d);\n", \
          q, a, q, q, b, q, q, tolower(a), tolower(b), int(rand() * 9999), q, q, int(rand() * 99999999), q, q, c, q, q, rfc, q, (rand() < 0.9)
      }
      print "COMMIT WORK;"
    }'
}

gen_pedidos() {  # N ARCHIVO_IDS_CLIENTES
  awk -v n="$1" -v seed="$SEED" -v idsfile="$2" "$AWK_COMMON"'
    BEGIN {
      srand(seed); q = "\047"
      while ((getline line < idsfile) > 0) ids[++ni] = line
      if (ni == 0) exit 3
      np = split("Laptop,Monitor,Teclado,Mouse,Impresora,Scanner,Tablet,Telefono,Auriculares,Webcam,Router,Switch,Disco Duro,Memoria USB,Proyector,UPS,Cable HDMI,Silla Ergonomica,Escritorio,Lampara LED", PR, ",")
      ne = split("Pendiente,Procesando,Enviado,Entregado,Cancelado", ES, ",")
      print "BEGIN WORK;"
      for (i = 1; i <= n; i++) {
        cant = 1 + int(rand() * 20); pu = 100 + int(rand() * 14900)
        printf "INSERT INTO pedidos (cliente_id,producto,cantidad,precio_unit,total,estado) VALUES (%d,%s%s%s,%d,%d.00,%d.00,%s%s%s);\n", \
          ids[int(rand() * ni) + 1], q, pick(PR, np), q, cant, pu, cant * pu, q, pick(ES, ne), q
      }
      print "COMMIT WORK;"
    }'
}

gen_updates() {  # N ARCHIVO_IDS_PEDIDOS
  awk -v n="$1" -v seed="$SEED" -v idsfile="$2" "$AWK_COMMON"'
    BEGIN {
      srand(seed); q = "\047"
      while ((getline line < idsfile) > 0) ids[++ni] = line
      if (ni == 0) exit 3
      ne = split("Pendiente,Procesando,Enviado,Entregado,Cancelado", ES, ",")
      print "BEGIN WORK;"
      for (i = 1; i <= n; i++)
        printf "UPDATE pedidos SET estado = %s%s%s, fecha_update = CURRENT YEAR TO SECOND WHERE pedido_id = %d;\n", q, pick(ES, ne), q, ids[int(rand() * ni) + 1]
      print "COMMIT WORK;"
    }'
}

gen_deletes() {  # N ARCHIVO_IDS_PEDIDOS  (sin repetición)
  awk -v n="$1" -v seed="$SEED" -v idsfile="$2" '
    BEGIN {
      srand(seed)
      while ((getline line < idsfile) > 0) ids[++ni] = line
      if (ni == 0) exit 3
      if (n > ni) n = ni
      print "BEGIN WORK;"
      while (c < n) { k = int(rand() * ni) + 1; if (!(k in used)) { used[k] = 1; c++; printf "DELETE FROM pedidos WHERE pedido_id = %d;\n", ids[k] } }
      print "COMMIT WORK;"
    }'
}

# --- operaciones -------------------------------------------------------------------------------
dump_ids() {  # dump_ids TABLA COLUMNA -> archivo temporal con los ids
  local f; f="$(workdir)/ids.$RANDOM"
  ifx_query "$SRC_DB" "SELECT $2 FROM $1" > "$f"
  printf '%s' "$f"
}

count_of() {  # count_of BASE TABLA
  local n; n="$(ifx_query "$1" "SELECT COUNT(*) FROM $2" 2>/dev/null)" || n="?"
  printf '%s' "${n:-?}"
}

need_pos_int() { [[ "${1:-}" =~ ^[0-9]+$ ]] && (( $1 > 0 )) || die "Se requiere un entero positivo (recibido: '${1:-}')."; }

op_insert_clientes() { need_pos_int "${1:-}"; info "Insertando $1 clientes en $SRC_DB..."; gen_clientes "$1" | ifx_sql "$SRC_DB" >/dev/null; ok "$1 clientes insertados."; }

op_insert_pedidos() {
  need_pos_int "${1:-}"
  local f; f="$(dump_ids clientes cliente_id)"
  [[ -s "$f" ]] || { warn "No hay clientes: inserte clientes primero."; return 1; }
  info "Insertando $1 pedidos en $SRC_DB..."; gen_pedidos "$1" "$f" | ifx_sql "$SRC_DB" >/dev/null; ok "$1 pedidos insertados."
}

op_update_pedidos() {
  need_pos_int "${1:-}"
  local f; f="$(dump_ids pedidos pedido_id)"
  [[ -s "$f" ]] || { warn "No hay pedidos para actualizar."; return 1; }
  info "Actualizando $1 pedidos en $SRC_DB..."; gen_updates "$1" "$f" | ifx_sql "$SRC_DB" >/dev/null; ok "$1 actualizaciones aplicadas."
}

op_delete_pedidos() {
  need_pos_int "${1:-}"
  local f; f="$(dump_ids pedidos pedido_id)"
  [[ -s "$f" ]] || { warn "No hay pedidos para borrar."; return 1; }
  info "Borrando hasta $1 pedidos en $SRC_DB..."; gen_deletes "$1" "$f" | ifx_sql "$SRC_DB" >/dev/null; ok "Borrado completado."
}

op_delete_all() {
  local c p
  c="$(count_of "$SRC_DB" clientes)"; p="$(count_of "$SRC_DB" pedidos)"
  warn "Se eliminarán $p pedidos y $c clientes de '$SRC_DB' (DELETE fila a fila)."
  confirm "¿Continuar?" || { warn "Cancelado."; return 0; }
  printf 'BEGIN WORK;\nDELETE FROM pedidos;\nDELETE FROM clientes;\nCOMMIT WORK;\n' | ifx_sql "$SRC_DB" >/dev/null
  ok "Tablas vaciadas."
}

op_initial_load() {
  info "Carga inicial: 1000 clientes y 2000 pedidos en lotes de 100/200..."
  for _ in $(seq 1 10); do op_insert_clientes 100 >/dev/null; op_insert_pedidos 200 >/dev/null; printf '.'; done
  echo; ok "Carga inicial completada: $(count_of "$SRC_DB" clientes) clientes, $(count_of "$SRC_DB" pedidos) pedidos."
}

op_counts() {
  header "Conteos"
  local sc sp tc tp
  sc="$(count_of "$SRC_DB" clientes)"; sp="$(count_of "$SRC_DB" pedidos)"
  printf '  %-10s %-14s clientes=%-8s pedidos=%s\n' "SOURCE" "$SRC_DB" "$sc" "$sp"
  if db_exists "$TGT_DB"; then
    tc="$(count_of "$TGT_DB" clientes)"; tp="$(count_of "$TGT_DB" pedidos)"
    printf '  %-10s %-14s clientes=%-8s pedidos=%s\n' "TARGET" "$TGT_DB" "$tc" "$tp"
    if [[ "$sc" == "$tc" && "$sp" == "$tp" ]]; then ok "Source y target coinciden."
    else warn "Diferencia: clientes ${sc}/${tc}, pedidos ${sp}/${tp} (normal si la replicación aún está en curso)."; fi
  else
    info "La base target '$TGT_DB' no existe en este servidor (puede estar en otro host)."
  fi
}

op_tail() {
  header "Últimos 10 pedidos de $SRC_DB"
  printf 'SELECT FIRST 10 pedido_id, cliente_id, producto, cantidad, total, estado, fecha_update FROM pedidos ORDER BY pedido_id DESC;\n' | ifx_sql "$SRC_DB"
}

op_trickle() {
  local secs="${1:-}" every="${2:-2}" end n
  need_pos_int "$secs"; need_pos_int "$every"
  end=$(( $(date +%s) + secs ))
  info "Carga continua durante ${secs}s (cada ${every}s). Ctrl+C para detener."
  while (( $(date +%s) < end )); do
    n=$(( RANDOM % 3 + 1 ))
    SEED="$(date +%s%N)"
    op_insert_pedidos "$n" >/dev/null || op_insert_clientes 5 >/dev/null
    op_update_pedidos "$n" >/dev/null || true
    if (( RANDOM % 10 == 0 )); then op_delete_pedidos 1 >/dev/null || true; fi
    printf '.'; sleep "$every"
  done
  echo; ok "Carga continua finalizada."
  op_counts
}

run_command() {
  case "$1" in
    initial-load)    op_initial_load ;;
    insert-clientes) op_insert_clientes "${2:-}" ;;
    insert-pedidos)  op_insert_pedidos  "${2:-}" ;;
    update-pedidos)  op_update_pedidos  "${2:-}" ;;
    delete-pedidos)  op_delete_pedidos  "${2:-}" ;;
    delete-all)      op_delete_all ;;
    trickle)         op_trickle "${2:-}" "${3:-2}" ;;
    counts)          op_counts ;;
    tail)            op_tail ;;
    *) die "Comando desconocido: $1 (use --help)" ;;
  esac
}

menu() {
  local opt n
  while true; do
    printf '\n%s== Demo IIDR — source: %s ==%s\n' "$C_BLUE$C_BOLD" "$SRC_DB" "$C_RST"
    cat <<'EOF'
  1) Carga inicial (1000 clientes + 2000 pedidos)
  2) Agregar clientes
  3) Agregar pedidos
  4) Actualizar pedidos
  5) Borrar pedidos
  6) Borrar TODO (DELETE)
  7) Carga continua (trickle)
  8) Conteos source / target
  9) Ver últimos pedidos
  0) Salir
EOF
    read -r -p "Opción: " opt || break
    case "$opt" in
      1) op_initial_load || true ;;
      2) read -r -p "  ¿Cuántos clientes? " n; op_insert_clientes "$n" || true ;;
      3) read -r -p "  ¿Cuántos pedidos? "  n; op_insert_pedidos  "$n" || true ;;
      4) read -r -p "  ¿Cuántas actualizaciones? " n; op_update_pedidos "$n" || true ;;
      5) read -r -p "  ¿Cuántos pedidos borrar? " n; op_delete_pedidos "$n" || true ;;
      6) op_delete_all || true ;;
      7) read -r -p "  ¿Durante cuántos segundos? " n; op_trickle "$n" || true ;;
      8) op_counts || true ;;
      9) op_tail || true ;;
      0) break ;;
      *) warn "Opción inválida." ;;
    esac
  done
}

if [[ -n "$CMD" ]]; then run_command "$CMD" "$ARG1" "$ARG2"; else menu; fi
