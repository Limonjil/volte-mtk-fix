#!/bin/sh
# Stub-environment tests for module/*.sh. No device needed.
# Usage: sh tests/run.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MOD="$ROOT/module"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
FAIL=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }
has() { if grep -q -- "$3" "$2" 2>/dev/null; then ok "$1"; else bad "$1 (no /$3/ in $(basename "$2"))"; fi; }
hasnt() { if grep -q -- "$3" "$2" 2>/dev/null; then bad "$1 (found /$3/)"; else ok "$1"; fi; }

# ---------- stubs ----------
mkdir -p "$TMP/bin" "$TMP/log" "$TMP/calls"
S="$TMP/bin"
cat >"$S/getprop" <<'EOF'
#!/bin/sh
case "$1" in
  ro.board.platform) echo "${STUB_PLATFORM:-mt6789}" ;;
  ro.hardware) echo "${STUB_HARDWARE:-mt6789}" ;;
  ro.product.board) echo "" ;;
  gsm.sim.state) echo "${STUB_SIM_STATE:-ABSENT,LOADED}" ;;
  gsm.operator.numeric) echo "${STUB_OPERATOR:-,25702}" ;;
  gsm.network.type) echo "${STUB_NET:-LTE}" ;;
  sys.boot_completed) echo "${STUB_BOOT:-1}" ;;
  *) echo "" ;;
esac
EOF
cat >"$S/resetprop" <<'EOF'
#!/bin/sh
echo "resetprop $*" >>"$STUB_CALLS"
[ "${STUB_RESETPROP_FAIL:-0}" = 1 ] && exit 1
exit 0
EOF
cat >"$S/content" <<'EOF'
#!/bin/sh
echo "content $*" >>"$STUB_CALLS"
case "$1" in
  query)
    case "$*" in
      *siminfo*) echo "Row: 0 _id=1" ;;
      *) echo "" ;;
    esac ;;
  insert|update|delete) exit "${STUB_CONTENT_RC:-0}" ;;
esac
exit 0
EOF
cat >"$S/pm" <<'EOF'
#!/bin/sh
echo "pm $*" >>"$STUB_CALLS"
case "$1" in
  list) echo "${STUB_PKG_LIST:-}" ;;
  install) echo "${STUB_PM_INSTALL_OUT:-Success}" ;;
  path) echo "${STUB_PKG_PATH:-package:/data/app/x/base.apk}" ;;
  uninstall) exit 0 ;;
esac
exit 0
EOF
cat >"$S/cmd" <<'EOF'
#!/bin/sh
echo "cmd $*" >>"$STUB_CALLS"
case "$*" in *get-ims-service*) echo "${STUB_IMS_SVC:-com.mediatek.ims}" ;; esac
exit 0
EOF
cat >"$S/dumpsys" <<'EOF'
#!/bin/sh
case "$1" in
  connectivity) [ "${STUB_IMS_UP:-1}" = 1 ] && echo "ni{MOBILE[LTE] CONNECTED extra: ims}" ;;
  telephony.registry) echo "mCallState=${STUB_CALL_STATE:-0}" ;;
esac
exit 0
EOF
cat >"$S/magiskpolicy" <<'EOF'
#!/bin/sh
echo "magiskpolicy $*" >>"$STUB_CALLS"
case "$*" in *';'*) echo "Syntax error in: $*"; exit 0 ;; esac
exit 0
EOF
cat >"$S/ksud" <<'EOF'
#!/bin/sh
echo "ksud $*" >>"$STUB_CALLS"
exit 0
EOF
cat >"$S/getconf" <<'EOF'
#!/bin/sh
[ "$1" = PAGE_SIZE ] && echo "${STUB_PAGE:-4096}"
exit 0
EOF
cat >"$S/pgrep" <<'EOF'
#!/bin/sh
[ -n "${STUB_PIDS:-}" ] && echo "$STUB_PIDS"
exit 0
EOF
cat >"$S/pkill" <<'EOF'
#!/bin/sh
echo "pkill $*" >>"$STUB_CALLS"
exit 1
EOF
chmod +x "$S"/* 2>/dev/null

run() { # run <script> [env...]
  script=$1
  shift
  calls="$TMP/calls/$script.calls"
  : >"$calls"
  env PATH="$S:$PATH" STUB_CALLS="$calls" VOLTE_LOG_DIR="$TMP/log" "$@" \
    sh "$MOD/$script" >/dev/null 2>&1
}

# ---------- static checks ----------
for f in post-fs-data.sh service.sh uninstall.sh; do
  if sh -n "$MOD/$f" 2>/dev/null; then ok "syntax: $f"; else bad "syntax: $f"; fi
done
if grep -q ';' "$MOD/sepolicy.rule"; then bad "sepolicy.rule: no semicolons"; else ok "sepolicy.rule: no semicolons"; fi
if [ -e "$MOD/system.prop" ]; then bad "system.prop removed (props are MTK-gated at runtime)"; else ok "system.prop removed"; fi
hasnt "service.sh: no kill -9" "$MOD/service.sh" "kill -9"
hasnt "service.sh: no unconditional dumpsys" "$MOD/service.sh" '^ *dumpsys connectivity'
has "service.sh: dumpsys gated by PROBE_INTERVAL" "$MOD/service.sh" 'PROBE_INTERVAL'
has "service.sh: repair cap exists" "$MOD/service.sh" 'MAX_FIXES'
has "uninstall.sh: resetprop -p --delete" "$MOD/uninstall.sh" 'resetprop -p --delete'
has "uninstall.sh: pm uninstall guarded by marker" "$MOD/uninstall.sh" 'installed_by_module'

# ---------- post-fs-data: MTK + magiskpolicy ----------
LOG="$TMP/log/post-fs-data.log"
: >"$LOG"
run post-fs-data.sh env STUB_PLATFORM=mt6789 STUB_HARDWARE=mt6789
has "post-fs-data MTK: props applied" "$LOG" "props: applied (MTK"
has "post-fs-data MTK: 8 props set" "$TMP/calls/post-fs-data.sh.calls" "persist.vendor.mtk_dynamic_ims_switch 0"
has "post-fs-data MTK: sepolicy via magiskpolicy" "$LOG" "sepolicy: applied via"
hasnt "post-fs-data MTK: no WARN about policy" "$LOG" "sepolicy skipped"

# ---------- post-fs-data: non-MTK ----------
: >"$LOG"
: >"$TMP/calls/post-fs-data.sh.calls"
run post-fs-data.sh env STUB_PLATFORM=qcom STUB_HARDWARE=qcom
has "post-fs-data non-MTK: props SKIP" "$LOG" "props: SKIP (non-MTK"
hasnt "post-fs-data non-MTK: no props written" "$TMP/calls/post-fs-data.sh.calls" "persist.dbg"
has "post-fs-data non-MTK: policy still attempted" "$LOG" "sepolicy: applied"

# ---------- post-fs-data: no policy tool ----------
mkdir -p "$TMP/bin-none"
for f in getprop resetprop content pm cmd dumpsys getconf; do cp "$S/$f" "$TMP/bin-none/"; done
: >"$LOG"
env PATH="$TMP/bin-none:$PATH" STUB_CALLS="$TMP/calls/none.calls" VOLTE_LOG_DIR="$TMP/log" \
  STUB_PLATFORM=mt6789 sh "$MOD/post-fs-data.sh" >/dev/null 2>&1
has "post-fs-data no tool: loud WARN" "$LOG" "WARN: sepolicy skipped (no magiskpolicy and no ksud)"

# ---------- uninstall: with marker ----------
: >"$TMP/log/uninstall.log"
: >"$TMP/log/installed_by_module"
run uninstall.sh env STUB_PKG_PATH=package:/data/app/x/base.apk
U="$TMP/calls/uninstall.sh.calls"
n=$(grep -c 'resetprop -p --delete' "$U" 2>/dev/null); n=${n:-0}
if [ "$n" = 8 ]; then ok "uninstall: 8 persist props deleted with -p"; else bad "uninstall: expected 8 prop deletes, got $n"; fi
has "uninstall: allow_ims_off included" "$U" "persist.dbg.allow_ims_off"
has "uninstall: pm uninstall called" "$U" "pm uninstall com.mediatek.ims"
has "uninstall: APN caveat logged" "$TMP/log/uninstall.log" "APN rows and volte_vt_enabled may stay"

# ---------- uninstall: no marker, vendor package ----------
: >"$TMP/log/uninstall.log"
rm -f "$TMP/log/installed_by_module"
run uninstall.sh env STUB_PKG_PATH=package:/system/priv-app/Ims/base.apk
U="$TMP/calls/uninstall.sh.calls"
hasnt "uninstall: no pm uninstall without marker" "$U" "pm uninstall"
has "uninstall: vendor package left in place" "$TMP/log/uninstall.log" "not installed by this module"

# ---------- watchdog decision logic ----------
export VOLTE_LOG_DIR="$TMP/log"
VOLTE_TEST=1 . "$MOD/service.sh"
t() { # t <name> <expected-action> <on_lte> <ims_up>
  watch_step "$3" "$4"
  if [ "$ACTION" = "$2" ]; then ok "watch: $1"; else bad "watch: $1 (expected $2, got $ACTION)"; fi
}
bad=0 fixes=0
t "1 bad tick -> none" none 1 0
t "2 bad ticks -> none" none 1 0
t "3 bad ticks -> repair" repair 1 0
bad=0
t "not on LTE -> none" none 0 0
watch_step 1 0; watch_step 1 0
t "IMS up resets counter" none 1 1
bad=0 fixes=3
watch_step 1 0; watch_step 1 0; watch_step 1 0
if [ "$ACTION" = give_up ]; then ok "watch: cap reached -> give_up"; else bad "watch: cap reached (got $ACTION)"; fi

printf '\n%s\n' "-----"
if [ "$FAIL" -eq 0 ]; then echo "ALL TESTS PASSED"; exit 0; fi
echo "$FAIL TEST(S) FAILED"; exit 1
