#!/bin/bash
# gg-offline.sh - diagnose and tune the Golden Gate SSD from your TAHOE (nothing runs inside Golden Gate).
#
#   sudo bash gg-offline.sh diag    read the SSD's logs of the last Golden Gate session -> ~/Desktop/gg-offline-diag.txt
#   sudo bash gg-offline.sh tune    switch off Spotlight indexing + Siri / Apple Intelligence / analysis daemons on the SSD
#   sudo bash gg-offline.sh undo    reverse "tune"
#   sudo bash gg-offline.sh icons   read-only: what are Finder and iconservicesagent saying? -> ~/Desktop/gg-icons-diag.txt
#   sudo bash gg-offline.sh render  read-only: Terminal / MenuBarAgent / WindowServer messages and RenderBox-style errors -> ~/Desktop/gg-render-diag.txt
#   sudo bash gg-offline.sh dlerrors  read-only: the FULL text of every library-load failure (e.g. a Metal driver that an app cannot load) -> ~/Desktop/gg-dlerrors.txt
#   sudo bash gg-offline.sh clearicons   move the SSD's icon caches aside (macOS rebuilds them on the next login)
#
# diag only reads. tune/undo only edit launchd override files and a Spotlight marker on the SSD's Data volume.
# Attach the SSD first. The three daemons the image itself disables (modelmanagerd, modelcatalogd, prngseedd) stay off.

MODE="${1:-}"
D="${DATA:-/Volumes/macOS - Data}"
R="${GG_SYS:-/Volumes/macOS}"
OUT="${OUT_FILE:-$HOME/Desktop/gg-offline-diag.txt}"

if [ -z "${GG_TEST:-}" ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  [ -d "$D/private/var/db" ] || diskutil mount disk3s1 >/dev/null 2>&1
  diskutil mount disk3s2 >/dev/null 2>&1
fi
[ -d "$D/private/var/db" ] || { echo "Golden Gate Data volume not found at: $D"; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "python3 is needed (your Tahoe has it)."; exit 1; }

PROJECT_OFF="com.apple.modelmanagerd com.apple.modelcatalogd com.apple.prngseedd"
EXTRA_OFF="com.apple.assistantd com.apple.Siri.agent com.apple.siriknowledged com.apple.siriinferenced com.apple.siriactionsd com.apple.assistant_service com.apple.intelligenceplatformd com.apple.intelligencecontextd com.apple.generativeexperiencesd com.apple.knowledgeconstructiond com.apple.photoanalysisd com.apple.mediaanalysisd com.apple.suggestd com.apple.parsecd com.apple.triald com.apple.findmy.findmylocateagent com.apple.findmylocateagent com.apple.icloud.findmydeviced com.apple.findmymacmessenger"

getlog() {
  W="$(mktemp -d /tmp/gg-offline.XXXXXX)"
  if [ -z "${GG_TEST:-}" ]; then
    echo "== collecting the SSD's logs (about a minute)"
    A="$W/gg.logarchive"; mkdir -p "$A"
    cp -R "$D/private/var/db/diagnostics/." "$A/"
    cp -R "$D/private/var/db/uuidtext/." "$A/"
    log collect --last 1m --output "$W/t.logarchive" >/dev/null 2>&1
    cp "$W/t.logarchive/Info.plist" "$A/Info.plist"
    log show --archive "$A" --style compact > "$W/full.txt" 2>/dev/null
  else
    cp "$GG_TEST_LOG" "$W/full.txt"
  fi
  [ -s "$W/full.txt" ] || { echo "Could not read the logs (is the SSD attached and was it booted?)."; exit 1; }

}

diag() {
  getlog
  GG_LOG="$W/full.txt" GG_DATA="$D" GG_OUT="$OUT" python3 - <<'PY'
import os, re, sys, glob, collections

log = os.environ["GG_LOG"]; data = os.environ["GG_DATA"]; out = os.environ["GG_OUT"]
lines = open(log, errors="replace").read().splitlines()

# last Golden Gate boot = from the last kernel "Boot args" line
start = 0
for i, l in enumerate(lines):
    if "Boot args" in l and "kernel[0:" in l:
        start = i
boot = lines[start:]
rx = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+\S+\s+([^\[\s]+)\[(\d+)(?::[0-9a-f]+)?\]\s?(.*)$")
parsed = []
for l in boot:
    m = rx.match(l)
    if m:
        parsed.append(m.groups())
O = []
def w(s=""): O.append(s)

w("Golden Gate offline diagnosis (last boot found in the SSD's logs)")
if parsed:
    w("Span: %s -> %s   (%d log lines)" % (parsed[0][0], parsed[-1][0], len(parsed)))
w("Boot-args: " + (boot[0][boot[0].find("Boot args"):][:260] if boot else "?"))
w()

# 1. chattiest processes
c = collections.Counter(p[1] for p in parsed)
w("== processes by log volume (busy processes are chatty)")
for name, n in c.most_common(18): w("  %7d  %s" % (n, name))
w()

# 2. shader compiles
comp = []
for t, proc, pid, msg in parsed:
    m = re.search(r"Compilation SUCCESS.*Time ([0-9.]+) ms", msg)
    if m: comp.append((float(m.group(1)), t))
begins = sum(1 for t, proc, pid, msg in parsed if "Compilation BEGIN" in msg)
fails = sum(1 for t, proc, pid, msg in parsed if "Failed to dlopen compiler plugin" in msg)
w("== Metal shader compiles (MTLCompilerService)")
w("  started: %d   finished OK: %d   plugin-load failures: %d" % (begins, len(comp), fails))
if comp:
    tot = sum(x for x, _ in comp)
    w("  total compile time: %.1f s   average: %.0f ms   slowest: %.0f ms" % (tot/1000, tot/len(comp), max(comp)[0]))
    w("  slowest five: " + ", ".join("%.0f ms @ %s" % (x, t[11:19]) for x, t in sorted(comp, reverse=True)[:5]))
    # compile time per minute
    per = collections.defaultdict(float)
    for x, t in comp: per[t[11:16]] += x
    w("  compile seconds per minute: " + "  ".join("%s=%.1f" % (k, v/1000) for k, v in sorted(per.items())[:30]))
w()

# 3. restart storms
ex = collections.Counter()
for t, proc, pid, msg in parsed:
    if proc == "launchd" and ("exited" in msg or "crashed" in msg):
        m = re.search(r"\[((?:system|pid/\d+|gui/\d+|user/\d+)/[^\]\s:]*)", msg)
        ex[(m.group(1) if m else msg[:60])] += 1
w("== services launchd saw exiting / crashing (restart loops)")
for k, n in ex.most_common(12): w("  %5d  %s" % (n, k))
w()

# 4. Intel display driver errors
ig = collections.Counter()
for t, proc, pid, msg in parsed:
    if "IGFB" in msg and "ERROR" in msg:
        ig[re.sub(r"\d+", "N", msg)[:110]] += 1
w("== Intel display driver (IGFB) errors")
for k, n in ig.most_common(8): w("  %5d  %s" % (n, k))
if not ig: w("  none")
w()

# 5. memory pressure / jetsam / hangs / spotlight
def cnt(*words):
    return sum(1 for t, proc, pid, msg in parsed if any(wd.lower() in (proc + " " + msg).lower() for wd in words))
w("== other signals (line counts)")
w("  memory pressure / jetsam : %d" % cnt("jetsam", "memorystatus", "memory pressure"))
w("  hang / spin / unresponsive: %d" % cnt("hang", "unresponsive", "spindump", "beachball"))
w("  Spotlight (mds, mdworker) : %d" % cnt("mds_stores", "mdworker", "mds["))
w("  hao / AOT                 : %d" % cnt("hao", "aot"))
w("  iconservicesagent         : %d" % cnt("iconservicesagent"))
w()

# 6. diagnostic reports
dr = os.path.join(data, "Library/Logs/DiagnosticReports")
w("== newest diagnostic reports")
files = sorted(glob.glob(dr + "/*"), key=lambda p: os.path.getmtime(p), reverse=True)[:25]
for p in files: w("  %s" % os.path.basename(p))
kinds = collections.Counter(os.path.splitext(os.path.basename(p))[1] or "dir" for p in glob.glob(dr + "/*"))
w("  types: " + ", ".join("%s=%d" % kv for kv in kinds.most_common()))
w()
for pat in ("*cpu_resource.diag", "*.hang", "*.spin"):
    hit = sorted(glob.glob(dr + "/" + pat), key=lambda p: os.path.getmtime(p), reverse=True)[:1]
    for p in hit:
        w("== head of newest %s: %s" % (pat, os.path.basename(p)))
        try:
            for l in open(p, errors="replace").read().splitlines()[:38]: w("  " + l[:200])
        except Exception as e:
            w("  (could not read: %s)" % e)
        w()

# 7. hao logs
hl = os.path.join(data, "private/var/log/hao")
w("== hao logs")
if os.path.isdir(hl):
    for p in sorted(glob.glob(hl + "/*")):
        w("  %s (%d bytes)" % (os.path.basename(p), os.path.getsize(p)))
        for l in open(p, errors="replace").read().splitlines()[-12:]: w("     " + l[:180])
else:
    w("  (none)")

open(out, "w").write("\n".join(O) + "\n")
print("\n".join(O[:34]))
print("...\nFull report: " + out)
PY
  rm -rf "$W"
  echo
  echo "Upload $OUT"
}


icons() {
  getlog
  OUT2="${OUT_FILE2:-$HOME/Desktop/gg-icons-diag.txt}"
  GG_LOG="$W/full.txt" GG_OUT="$OUT2" python3 - <<'PY'
import os, re, collections
lines = open(os.environ["GG_LOG"], errors="replace").read().splitlines()
start = 0
for i, l in enumerate(lines):
    if "Boot args" in l and "kernel[0:" in l: start = i
rx = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+(\S+)\s+([^\[\s]+)\[(\d+)(?::[0-9a-f]+)?\]\s?(.*)$")
rows = [m.groups() for m in (rx.match(l) for l in lines[start:]) if m]
def norm(m):
    m = re.sub(r"0x[0-9a-fA-F]+", "0xH", m)
    m = re.sub(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", "UUID", m)
    m = re.sub(r"\d+", "N", m)
    return m[:230]
O = []
def w(s=""): O.append(s)
w("Icon / Finder loop diagnosis (last boot)  %s -> %s" % (rows[0][0], rows[-1][0]) if rows else "no rows")
for proc in ("iconservicesagent", "Finder"):
    sub = [r for r in rows if r[2] == proc]
    w(); w("== %s: %d lines, by log level: %s" % (proc, len(sub), dict(collections.Counter(r[1] for r in sub))))
    c = collections.Counter(norm(r[4]) for r in sub)
    for msg, n in c.most_common(14): w("  %7d  %s" % (n, msg))
    errs = collections.Counter(norm(r[4]) for r in sub if r[1] in ("E", "F"))
    if errs:
        w("  -- error/fault lines only:")
        for msg, n in errs.most_common(8): w("  %7d  %s" % (n, msg))
w(); w("== Metal compile requests (MTLCompilerService)")
req = collections.Counter()
for r in rows:
    if r[2] == "MTLCompilerService":
        m = re.search(r"Build request: ([^\n]*)", r[4])
        if m: req[norm(m.group(1))[:90]] += 1
for k, n in req.most_common(10): w("  %6d  %s" % (n, k))
if not req: w("  (none logged)")
w(); w("== who asks for compiles (ParentProcessName)")
par = collections.Counter()
for r in rows:
    m = re.search(r"ParentProcessName=([A-Za-z0-9_.-]+)", r[4])
    if m: par[re.sub(r"_\d+$", "", m.group(1))] += 1
for k, n in par.most_common(8): w("  %6d  %s" % (n, k))
w(); w("== processes by line count per minute (top 6 per minute for the first 6 minutes)")
bymin = collections.defaultdict(collections.Counter)
for r in rows: bymin[r[0][11:16]][r[2]] += 1
for k in sorted(bymin)[:6]:
    w("  %s  %s" % (k, ", ".join("%s=%d" % kv for kv in bymin[k].most_common(6))))
open(os.environ["GG_OUT"], "w").write("\n".join(O) + "\n")
print("\n".join(O[:60])); print("...\nFull report: " + os.environ["GG_OUT"])
PY
  rm -rf "$W"
  echo; echo "Upload $OUT2"
}

render() {
  getlog
  OUT3="${OUT_FILE3:-$HOME/Desktop/gg-render-diag.txt}"
  GG_LOG="$W/full.txt" GG_OUT="$OUT3" python3 - <<'PY'
import os, re, collections
lines = open(os.environ["GG_LOG"], errors="replace").read().splitlines()
start = 0
for i, l in enumerate(lines):
    if "Boot args" in l and "kernel[0:" in l: start = i
rx = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+(\S+)\s+([^\[\s]+)\[(\d+)(?::[0-9a-f]+)?\]\s?(.*)$")
rows = [m.groups() for m in (rx.match(l) for l in lines[start:]) if m]
def norm(m):
    m = re.sub(r"0x[0-9a-fA-F]+", "0xH", m)
    m = re.sub(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", "UUID", m)
    return re.sub(r"\d+", "N", m)[:220]
O = []
def w(s=""): O.append(s)
w("Rendering diagnosis (last boot)  %s -> %s" % (rows[0][0], rows[-1][0]) if rows else "no rows")
for proc in ("Terminal", "MenuBarAgent", "WindowManager", "WindowServer"):
    sub = [r for r in rows if r[2] == proc]
    w(); w("== %s: %d lines, levels %s" % (proc, len(sub), dict(collections.Counter(r[1] for r in sub))))
    for msg, n in collections.Counter(norm(r[4]) for r in sub).most_common(9): w("  %7d  %s" % (n, msg))
    errs = collections.Counter(norm(r[4]) for r in sub if r[1] in ("E", "F"))
    if errs:
        w("  -- errors/faults:")
        for msg, n in errs.most_common(7): w("  %7d  %s" % (n, msg))
w(); w("== any process: messages that mention RenderBox / framebuffer / pipeline / shader / Metal errors")
hit = collections.Counter()
for t, lvl, proc, pid, msg in rows:
    if re.search(r"RenderBox|framebuffer|render pipeline|shader|Metal (failed|error)|MTLLibrary|newRenderPipeline|destination", msg, re.I) and lvl in ("E", "F", "Df", "A"):
        hit[(proc, norm(msg)[:150])] += 1
for (proc, msg), n in hit.most_common(16): w("  %6d  %-18s %s" % (n, proc, msg))
if not hit: w("  none")
open(os.environ["GG_OUT"], "w").write("\n".join(O) + "\n")
print("\n".join(O[:50])); print("...\nFull report: " + os.environ["GG_OUT"])
PY
  rm -rf "$W"
  echo; echo "Upload $OUT3"
}

dlerrors() {
  getlog
  OUT4="${OUT_FILE4:-$HOME/Desktop/gg-dlerrors.txt}"
  GG_LOG="$W/full.txt" GG_OUT="$OUT4" python3 - <<'PY'
import os, re, collections
lines = open(os.environ["GG_LOG"], errors="replace").read().splitlines()
start = 0
for i, l in enumerate(lines):
    if "Boot args" in l and "kernel[0:" in l: start = i
rx = re.compile(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+)\s+(\S+)\s+([^\[\s]+)\[(\d+)(?::[0-9a-f]+)?\]\s?(.*)$")
rows = [m.groups() for m in (rx.match(l) for l in lines[start:]) if m]
def norm(m):
    m = re.sub(r"0x[0-9a-fA-F]+", "0xH", m)
    m = re.sub(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}", "UUID", m)
    return re.sub(r"\(\d+\)", "(N)", m)
hits = collections.OrderedDict()
for t, lvl, proc, pid, msg in rows:
    if "dlopen(" in msg or "Error loading" in msg or "incompatible architecture" in msg or "Library not loaded" in msg:
        key = (proc, norm(msg)[:1100])
        if key not in hits: hits[key] = [0, t]
        hits[key][0] += 1
O = ["Library load failures in the last boot (full text, repeats collapsed)  %s -> %s" % (rows[0][0], rows[-1][0]) if rows else "no rows", ""]
byproc = collections.Counter()
for (proc, msg), (n, t) in hits.items(): byproc[proc] += n
O.append("by process: " + ", ".join("%s=%d" % kv for kv in byproc.most_common(15))); O.append("")
for (proc, msg), (n, t) in sorted(hits.items(), key=lambda kv: -kv[1][0])[:25]:
    O.append("[%d x, first %s] %s: %s" % (n, t[11:19], proc, msg)); O.append("")
open(os.environ["GG_OUT"], "w").write("\n".join(O) + "\n")
print("\n".join(O[:30])); print("...\nFull report: " + os.environ["GG_OUT"])
PY
  rm -rf "$W"
  echo; echo "Upload $OUT4"
}

clearicons() {
  GG_DATA="$D" python3 - <<'PY'
import os, glob, shutil, time
d = os.environ["GG_DATA"]
bak = os.path.join(d, "private/var/GG-IconCache-Backup", time.strftime("%Y%m%d-%H%M%S"))
moved = 0
for pat in ("private/var/folders/*/*/C/com.apple.iconservices*", "private/var/folders/*/*/C/com.apple.dock.iconcache"):
    for p in glob.glob(os.path.join(d, pat)):
        rel = os.path.relpath(p, d)
        dst = os.path.join(bak, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(p, dst); moved += 1
        print("moved:", rel)
print("%d icon cache item(s) moved to %s" % (moved, bak if moved else "(nothing found)"))
if moved: print("Restore by moving them back from that folder.")
PY
  if [ -z "${GG_TEST:-}" ]; then sync; fi
}

tune_or_undo() {
  ACTION="$1"
  GG_SYSROOT="$R" GG_DATA="$D" GG_ACTION="$ACTION" GG_LABELS="$PROJECT_OFF $EXTRA_OFF" GG_PROJECT="$PROJECT_OFF" python3 - <<'PY'
import os, glob, plistlib, sys
d = os.environ["GG_DATA"]; action = os.environ["GG_ACTION"]
labels = os.environ["GG_LABELS"].split(); project = set(os.environ["GG_PROJECT"].split())
# find the real launchd labels of the processes seen using CPU in your diag (Siri AI app, visual intelligence, widgets host...)
sysroot = os.environ.get("GG_SYSROOT", "/Volumes/macOS")
targets = ["Siri AI", "visualintelligenced", "sirittsd", "chronod", "searchpartyuseragent", "spotlightknowledged", "corespotlightd"]
found = set()
for sub in ("System/Library/LaunchDaemons", "System/Library/LaunchAgents", "Library/Apple/System/Library/LaunchDaemons", "Library/Apple/System/Library/LaunchAgents"):
    for pp in glob.glob(os.path.join(sysroot, sub, "*.plist")):
        try: pl = plistlib.load(open(pp, "rb"))
        except Exception: continue
        prog = " ".join([str(pl.get("Program", ""))] + [str(x) for x in pl.get("ProgramArguments", [])])
        if pl.get("Label") and any(t in prog for t in targets): found.add(pl["Label"])
extra = sorted(found - set(labels))
labels = labels + extra
print("launchd labels found by program name (%d): %s" % (len(extra), ", ".join(extra) or "none - is the system volume mounted at %s?" % sysroot))
ld = os.path.join(d, "private/var/db/com.apple.xpc.launchd")
os.makedirs(ld, exist_ok=True)

# which user ids exist on this volume
uids = []
for p in glob.glob(os.path.join(d, "private/var/db/dslocal/nodes/Default/users/*.plist")):
    try:
        rec = plistlib.load(open(p, "rb"))
        for u in rec.get("uid", []):
            if str(u).isdigit() and int(u) >= 500: uids.append(int(u))
    except Exception:
        pass
uids = sorted(set(uids)) or [501]

def edit(path):
    dd = plistlib.load(open(path, "rb")) if os.path.exists(path) else {}
    for L in labels:
        if action == "tune":
            dd[L] = True
        elif L not in project:
            dd.pop(L, None)
    with open(path, "wb") as f: plistlib.dump(dd, f, fmt=plistlib.FMT_BINARY)
    try: os.chown(path, 0, 0)
    except OSError: pass
    os.chmod(path, 0o644)

edit(os.path.join(ld, "disabled.plist"))
for u in uids: edit(os.path.join(ld, "disabled.%d.plist" % u))

# hide desktop widgets (their extensions crash-loop on this build)
for p in glob.glob(os.path.join(d, "private/var/db/dslocal/nodes/Default/users/*.plist")):
    try: rec = plistlib.load(open(p, "rb"))
    except Exception: continue
    uidv = [int(u) for u in rec.get("uid", []) if str(u).isdigit()]
    if not uidv or uidv[0] < 500: continue
    home = os.path.join(d, "Users", (rec.get("name") or ["?"])[0])
    pref = os.path.join(home, "Library/Preferences/com.apple.WindowManager.plist")
    if not os.path.isdir(os.path.dirname(pref)): continue
    cur = plistlib.load(open(pref, "rb")) if os.path.exists(pref) else {}
    for key in ("StandardHideWidgets", "StageManagerHideWidgets"):
        if action == "tune": cur[key] = True
        else: cur.pop(key, None)
    with open(pref, "wb") as f: plistlib.dump(cur, f)
    try: os.chown(pref, uidv[0], 20)
    except OSError: pass

marker = os.path.join(d, ".metadata_never_index")
if action == "tune":
    open(marker, "w").close()
elif os.path.exists(marker):
    os.remove(marker)
print("%s done for uids %s (%d daemon labels)." % (action, uids, len(labels)))
PY
  if [ -z "${GG_TEST:-}" ]; then
    if [ "$ACTION" = tune ]; then mdutil -i off "$D" 2>&1 | head -3; else mdutil -i on "$D" 2>&1 | head -3; fi
    sync
  fi
  echo "Spotlight marker and launchd overrides updated on the SSD's Data volume."
  echo "Eject the SSD volumes (or just restart) and boot Golden Gate."
}

case "$MODE" in
  diag) diag ;;
  icons) icons ;;
  render) render ;;
  dlerrors) dlerrors ;;
  clearicons) clearicons ;;
  tune) tune_or_undo tune ;;
  undo) tune_or_undo undo ;;
  *) echo "Usage: sudo bash $0 diag | icons | render | dlerrors | clearicons | tune | undo"; exit 1 ;;
esac
