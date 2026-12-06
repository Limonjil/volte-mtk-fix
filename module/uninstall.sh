#!/system/bin/sh
# Restore what the module changed. Runs at post-fs-data stage on Magisk,
# KernelSU and APatch: telephony providers are not running here, so APN rows and
# volte_vt_enabled cannot be cleaned - the NOTE below says so instead of lying.
MODDIR=${0%/*}
LOGDIR=${VOLTE_LOG_DIR:-/data/adb/volte_mtk_fix}
LOG="$LOGDIR/uninstall.log"
umask 077
mkdir -p "$LOGDIR" 2>/dev/null
: >>"$LOG" 2>/dev/null
chmod 600 "$LOG" 2>/dev/null
log() { echo "[$(date +%H:%M:%S)] $*" >>"$LOG" 2>/dev/null; }

# --- stop the watcher: by cmdline, not by a trusted pid file ---
stopped=0
if command -v pgrep >/dev/null 2>&1; then
  for p in $(pgrep -f "volte_mtk_fix/service.sh" 2>/dev/null); do
    kill "$p" 2>/dev/null && stopped=$((stopped+1))
  done
fi
if [ "$stopped" = 0 ] && command -v pkill >/dev/null 2>&1; then
  pkill -f "volte_mtk_fix/service.sh" 2>/dev/null && stopped=1
fi
log "watcher: stopped $stopped process(es)"

# --- delete the props from memory AND from /data/property (-p does both) ---
if ! command -v resetprop >/dev/null 2>&1; then
  log "WARN: resetprop not found - persist props stay on disk"
else
  for p in persist.dbg.volte_avail_ovr persist.dbg.wfc_avail_ovr \
           persist.dbg.allow_ims_off persist.vendor.mtk_dynamic_ims_switch \
           persist.vendor.mtk.volte.enable persist.vendor.volte_support \
           persist.vendor.radio.ims.pdn.notify persist.vendor.suppserv.query_volte_sub; do
    if resetprop -p --delete "$p" 2>/dev/null; then
      log "prop: deleted $p"
    else
      log "WARN: could not delete $p"
    fi
  done
fi

# --- staging file, then the package itself (only if this module installed it) ---
rm -f /data/local/tmp/com.mediatek.ims.apk

if [ -f "$LOGDIR/installed_by_module" ]; then
  path=$(pm path com.mediatek.ims 2>/dev/null | head -1)
  case "$path" in
    *package:/data/app/*)
      if pm uninstall com.mediatek.ims >/dev/null 2>&1; then
        log "pkg: uninstalled com.mediatek.ims (installed by this module)"
      else
        log "WARN: pm uninstall com.mediatek.ims failed"
      fi ;;
    '')
      log "pkg: com.mediatek.ims already absent" ;;
    *)
      log "NOTE: com.mediatek.ims is not a data app ($path) - left in place" ;;
  esac
else
  log "NOTE: com.mediatek.ims was not installed by this module - left in place"
fi

log "NOTE: IMS APN rows and volte_vt_enabled may stay: no telephony provider at this boot stage"
rm -f "$LOGDIR/service.log" "$LOGDIR/watchdog.log" "$LOGDIR/post-fs-data.log" \
      "$LOGDIR/installed_by_module" "$LOGDIR/install_failed" 2>/dev/null
log "uninstall done (this receipt stays in $LOG)"
