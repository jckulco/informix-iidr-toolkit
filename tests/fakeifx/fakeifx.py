#!/usr/bin/env python3
"""
fakeifx.py — Informix 12.10 SIMULADO, solo para pruebas del toolkit.

NO es Informix: emula únicamente el comportamiento que el toolkit consume
(onstat/oninit/onmode/onspaces/ontape/dbaccess) y valida las mismas precondiciones
que el motor real exige (modo 660 en chunks, onconfig no 600, modo 700 en el
directorio de archive, bases/espacios existentes). Permite ejercitar de extremo a
extremo los scripts sin medios de IBM.

Uso (a través de envoltorios bash en $INFORMIXDIR/bin):  fakeifx.py <herramienta> [args...]
"""
import os
import re
import signal
import socket
import subprocess
import sys
import time

IFX = os.environ.get("INFORMIXDIR", "")
ST = os.path.join(IFX, ".fake", "state")
os.makedirs(ST, exist_ok=True)
BASE_VERSION = "12.10.FC15W1"


def rd(name, default=""):
    p = os.path.join(ST, name)
    return open(p).read() if os.path.exists(p) else default


def wr(name, data):
    with open(os.path.join(ST, name), "w") as f:
        f.write(data)


def ap(name, data):
    with open(os.path.join(ST, name), "a") as f:
        f.write(data)


def online():
    return rd("online").strip() == "1"


def log(msg):
    os.makedirs(os.path.join(IFX, "tmp"), exist_ok=True)
    with open(os.path.join(IFX, "tmp", "online.log"), "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def conf_path():
    return os.path.join(IFX, "etc", os.environ.get("ONCONFIG", "onconfig"))


def conf_get(param):
    try:
        for line in open(conf_path()):
            t = line.split()
            if t and not t[0].startswith("#") and t[0] == param:
                return t[1] if len(t) > 1 else ""
    except OSError:
        pass
    return ""


def die(msg, code=1):
    print(msg, file=sys.stderr)
    sys.exit(code)


def mode_of(path):
    return os.stat(path).st_mode & 0o777


# ----------------------------------------------------------------------------- listener
def listen(host, port):
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind((host, int(port)))
    s.listen(16)
    while True:
        c, _ = s.accept()
        c.close()


def start_listener():
    server = conf_get("DBSERVERNAME")
    sh = os.environ.get("INFORMIXSQLHOSTS", os.path.join(IFX, "etc", "sqlhosts"))
    host = port = None
    for line in open(sh):
        t = line.split()
        if len(t) >= 4 and t[0] == server:
            host, port = t[2], t[3]
    if not host:
        die("fake oninit: sin entrada sqlhosts para %s" % server)
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "_listen", host, port],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    wr("listener.pid", str(p.pid))
    time.sleep(0.4)
    if p.poll() is not None:
        die("fake oninit: no se pudo escuchar en %s:%s (¿puerto en uso?)" % (host, port))


def stop_listener():
    try:
        os.kill(int(rd("listener.pid") or 0), signal.SIGTERM)
    except (ProcessLookupError, ValueError, PermissionError):
        pass


# ----------------------------------------------------------------------------- herramientas
def t_oninit(args):
    flags = "".join(a.lstrip("-") for a in args if a.startswith("-"))
    init = "i" in flags
    if online():
        die("oninit: shared memory already exists")
    if not os.path.exists(conf_path()):
        die("oninit: no existe %s" % conf_path())
    if mode_of(conf_path()) == 0o600:
        die("oninit: onconfig 'too secure' (600)")
    if mode_of(conf_path()) & 0o002:
        die("oninit: onconfig world-writable")
    root = conf_get("ROOTPATH")
    if not root or not os.path.exists(root):
        die("oninit: ROOTPATH inexistente: %s" % root)
    if mode_of(root) != 0o660:
        log("ERROR: chunk %s must have READ/WRITE permissions for owner and group (660)" % root)
        die("oninit: permisos de chunk incorrectos")
    if os.stat(root).st_uid != os.getuid():
        die("oninit: el chunk raíz no pertenece al usuario del motor")
    if init:
        for f in os.listdir(ST):
            if f != "edition":   # la licencia/edición sobrevive a un disk init
                os.remove(os.path.join(ST, f))
        wr("spaces", "rootdbs\n")
        wr("dbs", "sysmaster\nsysadmin\nsysutils\nsysuser\n")
        wr("initialized", "1")
        with open(root, "w") as fh:
            fh.write("FAKE-ROOT-CHUNK\n")
    elif rd("initialized") != "1":
        die("oninit: la instancia no está inicializada (use -i)")
    start_listener()
    wr("online", "1")
    log("IBM Informix Dynamic Server Version %s -- On-Line (fake)" % BASE_VERSION)
    print("oninit: engine On-Line")


def t_onstat(args):
    ed = rd("edition").strip()
    ver = BASE_VERSION + ed
    if args == ["-V"]:
        print("IBM Informix Dynamic Server Version %s" % ver)
        return
    if args == ["-"]:
        if online():
            print("IBM Informix Dynamic Server Version %s -- On-Line -- Up 00:00:10 -- 100000 Kbytes" % ver)
            sys.exit(5)
        print("shared memory not initialized for INFORMIXSERVER '%s'" % os.environ.get("INFORMIXSERVER", "?"))
        sys.exit(255)
    if args == ["-d"]:
        if not online():
            die("shared memory not initialized", 255)
        print("Dbspaces")
        for s in rd("spaces").split():
            print("a1b2c3 1 0x60001 1 1 2048 N BA informix %s" % s)
        return
    die("fake onstat: opción no soportada %s" % args)


def t_onmode(args):
    if args == ["-ky"]:
        if not online():
            die("onmode: shared memory not initialized", 255)
        stop_listener()
        wr("online", "0")
        log("fake: shutdown")
        return
    if len(args) == 2 and args[0] == "-wf":
        if not online():
            die("onmode: shared memory not initialized", 255)
        k, _, v = args[1].partition("=")
        lines, done = [], False
        for line in open(conf_path()):
            t = line.split()
            if t and t[0] == k:
                lines.append("%s %s\n" % (k, v))
                done = True
            else:
                lines.append(line)
        if not done:
            lines.append("%s %s\n" % (k, v))
        with open(conf_path(), "w") as f:
            f.writelines(lines)
        print("Value of %s has been changed to %s." % (k, v))
        return
    die("fake onmode: opción no soportada %s" % args)


def t_onspaces(args):
    if not online():
        die("onspaces: shared memory not initialized", 255)
    a = list(args)
    if not a or a[0] != "-c":
        die("fake onspaces: solo -c")
    name = path = size = None
    for i, x in enumerate(a):
        if x in ("-d", "-S") and i + 1 < len(a):
            name = a[i + 1]
        if x == "-p":
            path = a[i + 1]
        if x == "-s":
            size = a[i + 1]
    if not (name and path and size and size.isdigit() and int(size) > 0):
        die("onspaces: argumentos inválidos %s" % args)
    if not os.path.exists(path):
        die("onspaces: el chunk %s no existe" % path)
    if mode_of(path) != 0o660:
        die("onspaces: el chunk debe tener permisos 660")
    if name in rd("spaces").split():
        die("onspaces: el espacio %s ya existe" % name)
    ap("spaces", name + "\n")
    print("Space successfully added.")


def t_ontape(args):
    if online() is False:
        die("ontape: motor fuera de línea", 255)
    tape = conf_get("TAPEDEV")
    if not os.path.isdir(tape):
        die("ontape: TAPEDEV no es un directorio")
    # Modo exigido: 700 (estilo 14.10) o 770 (estilo 12.10, según el archivo de estado ontape_mode)
    need = int(rd("ontape_mode").strip() or "700", 8)
    if mode_of(tape) != need:
        if need == 0o770:
            print("Directory must have RWX permission for owner/group informix %s/ \nArchive failed - function open archive tape failed code -1 errno 0 \n\nProgram over." % tape)
            sys.exit(1)
        print("Bad READ/WRITE permissions on archive directory\nProgram over.")
        sys.exit(1)
    open(os.path.join(tape, "%s_%s_L0" % (os.uname().nodename, conf_get("SERVERNUM"))), "w").write("FAKE ARCHIVE\n")
    print("Archive level 0 completed.\n\nProgram over.")   # el ontape real también imprime "Program over." al terminar bien


# ----------------------------------------------------------------------------- dbaccess
def sql_fail(code, text, line=1):
    print("\n  %s: %s\n\nError in line %d\nNear character position 1" % (code, text, line))
    sys.exit(1)


def count_get(db, tbl):
    v = rd("cnt_%s_%s" % (db, tbl)).strip()
    return int(v) if v else 0


def count_set(db, tbl, n):
    wr("cnt_%s_%s" % (db, tbl), str(max(0, n)))


def select(db, query):
    q = " ".join(query.split())
    dbs = rd("dbs").split()
    m = re.match(r"SELECT name FROM sysdatabases WHERE name = '(\w+)'", q, re.I)
    if m:
        return [[m.group(1)]] if m.group(1) in dbs else []
    m = re.match(r"SELECT is_logging, is_buff_log, is_ansi FROM sysdatabases WHERE name = '(\w+)'", q, re.I)
    if m:
        return [["1", "0", "0"]] if m.group(1) in dbs else []
    if re.match(r"SELECT COUNT\(\*\) FROM sysprocedures WHERE procname LIKE 'cdc%'", q, re.I):
        return [["7"]] if db == "syscdcv1" else [["0"]]
    if re.match(r"SELECT name, is_sbspace, is_temp FROM sysdbspaces", q, re.I):
        return [[n, "1" if n.startswith("sbspace") else "0", "1" if n.startswith("temp") else "0"]
                for n in rd("spaces").split()]
    if re.match(r"SELECT name FROM sysdatabases WHERE name NOT IN", q, re.I):
        return [[n] for n in dbs if not n.startswith("sys")]
    if re.match(r"SELECT COUNT\(\*\) FROM syscolumns", q, re.I):
        return [["0"]]
    if re.match(r"SELECT COUNT\(\*\) FROM systables WHERE tabid = 1", q, re.I):
        return [["1"]]
    m = re.match(r"SELECT usertype FROM sysusers WHERE username = '(\w+)'", q, re.I)
    if m:
        return [["D"]] if ("%s %s" % (db, m.group(1))) in rd("grants").splitlines() else []
    m = re.match(r"SELECT COUNT\(\*\) FROM (\w+)$", q, re.I)
    if m:
        if m.group(1) not in rd("tables_" + db).split():
            sql_fail(206, "The specified table (%s) is not in the database." % m.group(1))
        return [[str(count_get(db, m.group(1)))]]
    m = re.match(r"SELECT (\w+) FROM (clientes|pedidos)$", q, re.I)
    if m:
        return [[str(i)] for i in range(1, count_get(db, m.group(2)) + 1)]
    if q.upper().startswith("SELECT T.TABNAME FROM SYSTABLES"):
        return []
    return []


def run_stmt(db, stmt):
    s = stmt.strip()
    if not s:
        return
    ap("sql.log", "[%s] %s\n" % (db, " ".join(s.split())))
    u = " ".join(s.split())
    m = re.match(r"UNLOAD TO '([^']+)' DELIMITER '\|' (SELECT .*)$", u, re.I)
    if m:
        rows = select(db, m.group(2))
        with open(m.group(1), "w") as f:
            for r in rows:
                f.write("|".join(r) + "|\n")
        return
    m = re.match(r"CREATE DATABASE (\w+) IN (\w+) WITH LOG$", u, re.I)
    if m:
        if m.group(1) in rd("dbs").split():
            sql_fail(330, "Cannot create database (already exists).")
        if m.group(2) not in rd("spaces").split():
            sql_fail(131, "dbspace %s does not exist." % m.group(2))
        ap("dbs", m.group(1) + "\n")
        print("Database created.")
        return
    m = re.match(r"GRANT DBA TO (\w+)$", u, re.I)
    if m:
        ap("grants", "%s %s\n" % (db, m.group(1)))
        print("Permission granted.")
        return
    m = re.match(r"CREATE TABLE (?:IF NOT EXISTS )?(\w+)", u, re.I)
    if m:
        if m.group(1) not in rd("tables_" + db).split():
            ap("tables_" + db, m.group(1) + "\n")
        return
    m = re.match(r"INSERT INTO (\w+)", u, re.I)
    if m:
        count_set(db, m.group(1), count_get(db, m.group(1)) + 1)
        return
    m = re.match(r"DELETE FROM (\w+)(.*)$", u, re.I)
    if m:
        if "WHERE" in m.group(2).upper():
            count_set(db, m.group(1), count_get(db, m.group(1)) - 1)
        else:
            count_set(db, m.group(1), 0)
        return
    m = re.match(r"EXECUTE FUNCTION cdc_set_fullrowlogging\('([^']+)', (\d)\)$", u, re.I)
    if m:
        if db != "syscdcv1":
            sql_fail(674, "Routine (cdc_set_fullrowlogging) can not be resolved.")
        ap("frl.log", "%s %s\n" % (m.group(1), m.group(2)))
        print("(expression)  0")
        return
    if u.upper().startswith("SELECT FIRST"):
        print("pedido_id cliente_id producto ...")
        return
    # BEGIN/COMMIT WORK, UPDATE, CREATE INDEX, etc.: aceptados sin efecto observable


def t_dbaccess(args):
    if len(args) < 2:
        die("fake dbaccess: uso dbaccess BASE -|archivo")
    db, src = args[0], args[1]
    if not online():
        print("\n  908: Attempt to connect to database server (%s) failed." % os.environ.get("INFORMIXSERVER"))
        sys.exit(1)
    sql = sys.stdin.read() if src == "-" else open(src).read()
    if src != "-" and os.path.basename(src) == "syscdcv1.sql":
        if "syscdcv1" not in rd("dbs").split():
            ap("dbs", "syscdcv1\n")
        print("Database created.")
        return
    if db != "-" and db not in rd("dbs").split():
        sql_fail(329, "Database not found or no system permission.")
    cur = "sysmaster" if db == "-" else db
    sql = "\n".join(l for l in sql.splitlines() if not l.lstrip().startswith("--"))
    for st in sql.split(";"):
        run_stmt(cur, st)


TOOLS = {"oninit": t_oninit, "onstat": t_onstat, "onmode": t_onmode, "onspaces": t_onspaces,
         "ontape": t_ontape, "dbaccess": t_dbaccess, "onclean": lambda a: None}

if __name__ == "__main__":
    if len(sys.argv) < 2:
        die("uso: fakeifx.py <herramienta> [args]")
    if sys.argv[1] == "_listen":
        listen(sys.argv[2], sys.argv[3])
    tool = sys.argv[1]
    if tool not in TOOLS:
        die("herramienta desconocida: " + tool)
    TOOLS[tool](sys.argv[2:])
