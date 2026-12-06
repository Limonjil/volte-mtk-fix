#!/system/bin/sh
# post-fs-data: MTK-only props + SELinux allowances.
# Budget: Magisk gives 10 s. No sleep, no network, no setprop (deadlock risk).
MODDIR=${0%/*}
LOGDIR=${VOLTE_LOG_DIR:-/data/adb/volte_mtk_fix}
LOG="$LOGDIR/post-fs-data.log"
umask 077
mkdir -p "$LOGDIR" 2>/dev/null
chmod 700 "$LOGDIR" 2>/dev/null
: >>"$LOG" 2>/dev/null
chmod 600 "$LOG" 2>/dev/null
log() { echo "[$(date +%H:%M:%S)] $*" >>"$LOG" 2>/dev/null; }

is_mtk() {
  case "$(getprop ro.board.platform)$(getprop ro.hardware)$(getprop ro.product.board)" in
    *mt[0-9]*|*MT[0-9]*|*mtk*|*MTK*) return 0 ;;
  esac
  return 1
}

# --- props: MTK only, and -p so uninstall.sh can delete them from storage ---
set_props() {
  for kv in "$@"; do
    k=${kv%%=*}
    v=${kv#*=}
    if resetprop -p "$k" "$v" 2>>"$LOG"; then
      log "prop: $k=$v"
    else
      log "WARN: resetprop failed: $k"
    fi
  done
}

if is_mtk; then
  set_props \
    persist.dbg.volte_avail_ovr=1 \
    persist.dbg.wfc_avail_ovr=1 \
    persist.dbg.allow_ims_off=0 \
    persist.vendor.mtk_dynamic_ims_switch=0 \
    persist.vendor.mtk.volte.enable=1 \
    persist.vendor.volte_support=1 \
    persist.vendor.radio.ims.pdn.notify=1 \
    persist.vendor.suppserv.query_volte_sub=1
  log "props: applied (MTK $(getprop ro.board.platform))"
else
  log "props: SKIP (non-MTK: $(getprop ro.board.platform)/$(getprop ro.hardware))"
fi

# --- SELinux: find the tool per manager, judge by output, never exit silently ---
POLICY=
for c in magiskpolicy /data/adb/magisk/magiskpolicy /data/adb/ap/bin/magiskpolicy; do
  if command -v "$c" >/dev/null 2>&1; then POLICY=$c; break; fi
done

sepolicy_apply() {
  rule=$1
  if [ -n "$POLICY" ]; then
    out=$("$POLICY" --live "$rule" 2>&1)
    case "$out" in
      *"Syntax error"*|*"does not exist"*|*"undefined"*|*"error"*)
        log "WARN: sepolicy rejected by $POLICY: $out" ;;
      *) log "sepolicy: applied via $POLICY: $rule" ;;
    esac
    return 0
  fi
  if command -v ksud >/dev/null 2>&1; then
    out=$(ksud sepolicy patch "$rule" 2>&1)
    case "$out" in
      *"invalid"*|*"error"*|*"not found"*)
        log "WARN: sepolicy rejected by ksud: $out" ;;
      *) log "sepolicy: applied via ksud: $rule" ;;
    esac
    return 0
  fi
  log "WARN: sepolicy skipped (no magiskpolicy and no ksud)"
  return 1
}

sepolicy_apply "allow radio vendor_mtk_ims_prop file { read open getattr map }"
sepolicy_apply "allow radio vendor_mtk_ims_eims_pdn_prop file { read open getattr map }"

log "post-fs-data done (policy tool: ${POLICY:-ksud/none})"
