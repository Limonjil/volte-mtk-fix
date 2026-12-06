#!/system/bin/sh
# VoLTE/IMS auto-fix for MediaTek GSIs (Android 15+). Runtime only:
# no mounts, no partition patches, nothing that can bootloop the device.
MODDIR=${0%/*}
LOGDIR=${VOLTE_LOG_DIR:-/data/adb/volte_mtk_fix}
LOG="$LOGDIR/service.log"
umask 077
mkdir -p "$LOGDIR" 2>/dev/null
chmod 700 "$LOGDIR" 2>/dev/null
chmod 600 "$LOGDIR/watchdog.log" 2>/dev/null
: >>"$LOG" 2>/dev/null
chmod 600 "$LOG" 2>/dev/null
log() { echo "[$(date +%H:%M:%S)] $*" >>"$LOG" 2>/dev/null; }

APK_NAME=com.mediatek.ims
# sha256 of files/com.mediatek.ims.apk shipped in this module; a different
# payload is refused instead of installed.
APK_SHA=2ea638def3891b3105f16ea0151a36b1295f24349ff61ac4ea5929fe3650b04e
MAX_FIXES=3          # repairs per boot, then the watchdog gives up
BAD_TICKS=3          # consecutive bad probes before a repair
PROBE_INTERVAL=60    # seconds between connectivity dumps
TICK=20

is_mtk() {
  case "$(getprop ro.board.platform)$(getprop ro.hardware)$(getprop ro.product.board)" in
    *mt[0-9]*|*MT[0-9]*|*mtk*|*MTK*) return 0 ;;
  esac
  return 1
}

# SIM slots that are actually loaded, derived from gsm.sim.state ("ABSENT,LOADED").
sim_slots() {
  i=0
  for st in $(getprop gsm.sim.state | tr ',' ' '); do
    case "$st" in *LOADED*) echo "$i" ;; esac
    i=$((i+1))
  done
}

sub_ids() {
  content query --uri content://telephony/siminfo --projection _id 2>/dev/null \
    | grep -oE '_id=[0-9]+' | cut -d= -f2 | sort -u
}

wait_boot() {
  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 90 ]; do
    sleep 2
    i=$((i+1))
  done
  log "boot_completed=$(getprop sys.boot_completed) after $((i*2))s"
}

wait_sim() {
  i=0
  while [ "$i" -lt 60 ]; do
    case "$(getprop gsm.sim.state)" in *LOADED*) return 0 ;; esac
    sleep 2
    i=$((i+1))
  done
  log "WARN: no LOADED SIM after 120s (gsm.sim.state=$(getprop gsm.sim.state))"
  return 1
}

env_guard() {
  page=$(getconf PAGE_SIZE 2>/dev/null)
  case "$page" in ''|*[!0-9]*) page=4096 ;; esac
  if [ "$page" -gt 4096 ]; then
    log "WARN: PAGE_SIZE=$page: the MTK vendor IMS stack is built for 4 KB pages, VoLTE will probably not start"
  fi
  slot=$(sim_slots | head -1)
  if [ -n "$slot" ]; then
    svc=$(cmd phone ims get-ims-service -s "$slot" -d 2>/dev/null)
    case "$svc" in
      *"$APK_NAME"*) log "env: device IMS service = $svc (slot $slot)" ;;
      '') log "WARN: env: cannot read IMS service (cmd phone ims unavailable)" ;;
      *) log "env: device IMS service = $svc, not $APK_NAME (slot $slot)" ;;
    esac
  fi
}

# Install the payload only if absent, only if its hash matches, and only once:
# a failed attempt is recorded and not retried until the module is reinstalled.
ensure_apk() {
  if pm list packages 2>/dev/null | grep -q "package:$APK_NAME"; then
    log "apk: $APK_NAME present"
    return 0
  fi
  if [ -f "$LOGDIR/install_failed" ]; then
    log "apk: earlier install failed, not retrying (reinstall the module to reset)"
    return 1
  fi
  apk="$MODDIR/files/$APK_NAME.apk"
  if [ ! -f "$apk" ]; then
    log "WARN: apk payload missing: $apk"
    return 1
  fi
  got=$(sha256sum "$apk" 2>/dev/null | cut -d' ' -f1)
  if [ "$got" != "$APK_SHA" ]; then
    log "ERROR: payload sha256=$got, expected $APK_SHA - refusing to install"
    : >"$LOGDIR/install_failed"
    chmod 600 "$LOGDIR/install_failed" 2>/dev/null
    return 1
  fi
  if ! cp -f "$apk" "/data/local/tmp/$APK_NAME.apk"; then
    log "WARN: cannot stage payload in /data/local/tmp"
    return 1
  fi
  chmod 644 "/data/local/tmp/$APK_NAME.apk" 2>/dev/null
  out=$(pm install -r -g "/data/local/tmp/$APK_NAME.apk" 2>&1)
  rc=$?
  rm -f "/data/local/tmp/$APK_NAME.apk"
  case "$out" in
    *Success*)
      : >"$LOGDIR/installed_by_module"
      chmod 600 "$LOGDIR/installed_by_module" 2>/dev/null
      log "apk: installed $APK_NAME (rc=$rc)"
      return 0 ;;
  esac
  log "ERROR: pm install failed (rc=$rc): $out"
  : >"$LOGDIR/install_failed"
  chmod 600 "$LOGDIR/install_failed" 2>/dev/null
  return 1
}

# Make the framework actually use the MTK IMS client. On a GSI this is normally
# provided by an RRO (e.g. me.phh.treble.overlay.mtkims); without it the APK is
# just an unused package and VoLTE stays off.
ensure_ims_service() {
  ok=0
  for s in $(sim_slots); do
    cur=$(cmd phone ims get-ims-service -s "$s" -d 2>/dev/null)
    case "$cur" in
      *"$APK_NAME"*) log "ims-service: slot $s = $cur"; ok=1; continue ;;
    esac
    cmd phone ims set-ims-service -d -s "$s" "$APK_NAME" >/dev/null 2>&1
    now=$(cmd phone ims get-ims-service -s "$s" -d 2>/dev/null)
    case "$now" in
      *"$APK_NAME"*) log "ims-service: slot $s set to $APK_NAME (was '$cur')"; ok=1 ;;
      *) log "ERROR: ims-service slot $s = '$now' (was '$cur'); this GSI needs an IMS overlay or a carrier override" ;;
    esac
  done
  [ "$ok" = 1 ]
}

ensure_apn() {
  for num in $(getprop gsm.operator.numeric | tr ',' ' '); do
    case "$num" in ''|*[!0-9]*) continue ;; esac
    [ ${#num} -lt 5 ] && continue
    mcc=$(echo "$num" | cut -c1-3)
    mnc=$(echo "$num" | cut -c4-)
    have=$(content query --uri content://telephony/carriers \
           --where "numeric='$num' AND type='ims'" 2>/dev/null | grep -c "type=ims")
    case "$have" in ''|*[!0-9]*) have=0 ;; esac
    if [ "$have" -gt 0 ]; then
      log "apn: 'ims' already present for $num"
      continue
    fi
    if content insert --uri content://telephony/carriers \
        --bind name:s:"IMS ($num)" --bind numeric:s:"$num" \
        --bind mcc:s:"$mcc" --bind mnc:s:"$mnc" \
        --bind apn:s:ims --bind type:s:ims \
        --bind protocol:s:IPV4V6 --bind roaming_protocol:s:IPV4V6 \
        --bind carrier_enabled:i:1 --bind user_visible:i:1 \
        --bind user_editable:i:1 --bind owned_by:i:1 --bind edited:i:0 \
        --bind authtype:i:-1 >/dev/null 2>>"$LOG"; then
      log "apn: added 'ims' for $num"
    else
      log "ERROR: apn insert failed for $num"
    fi
  done
}

set_vt() {
  for id in $(sub_ids); do
    if content update --uri content://telephony/siminfo --where "_id=$id" \
        --bind volte_vt_enabled:i:1 >/dev/null 2>>"$LOG"; then
      log "vt: volte_vt_enabled=1 (sub _id=$id)"
    else
      log "WARN: vt update failed (sub _id=$id)"
    fi
  done
}

configure() {
  ensure_apn
  set_vt
  ensure_ims_service
}

probe_ims() { dumpsys connectivity 2>/dev/null | grep -q "extra: ims"; }

# One watchdog step. Sets ACTION to none|repair|give_up; keeps counters in
# bad/fixes. Pure decision logic - no side effects, so it is testable.
watch_step() {
  on_lte=$1
  ims_up=$2
  if [ "$on_lte" = 1 ] && [ "$ims_up" = 0 ]; then
    bad=$((bad+1))
  else
    bad=0
  fi
  if [ "$bad" -lt "$BAD_TICKS" ]; then
    ACTION=none
    return 0
  fi
  if [ "$fixes" -ge "$MAX_FIXES" ]; then
    ACTION=give_up
    return 0
  fi
  ACTION=repair
}

call_active() { dumpsys telephony.registry 2>/dev/null | grep -qE 'mCallState=[12]'; }

watch_loop() {
  bad=0
  fixes=0
  last_probe=0
  last_cfg="$(getprop gsm.operator.numeric)|$(getprop gsm.sim.state)"
  last_state=""
  while :; do
    sleep "$TICK"
    cfg="$(getprop gsm.operator.numeric)|$(getprop gsm.sim.state)"
    if [ "$cfg" != "$last_cfg" ]; then
      last_cfg=$cfg
      log "watcher: SIM/PLMN changed -> reconfigure"
      configure
    fi
    nt=$(getprop gsm.network.type)
    case "$nt" in *LTE*) on_lte=1 ;; *) on_lte=0 ;; esac
    now=$(date +%s)
    ims_up=1
    if [ "$on_lte" = 1 ] && [ $((now - last_probe)) -ge "$PROBE_INTERVAL" ]; then
      last_probe=$now
      if probe_ims; then ims_up=1; else ims_up=0; fi
    fi
    watch_step "$on_lte" "$ims_up"
    case "$ACTION" in
      none) ;;
      give_up)
        log "watcher: giving up for this boot after $fixes repairs (bad=$bad)"
        return 0 ;;
      repair)
        if call_active; then
          log "watcher: call active, repair deferred"
          bad=0
        else
          fixes=$((fixes+1))
          log "watcher: no IMS PDN on LTE for $BAD_TICKS probes -> reinit #$fixes"
          for s in $(sim_slots); do
            cmd phone ims disable -s "$s" >/dev/null 2>&1
            sleep 1
            cmd phone ims enable -s "$s" >/dev/null 2>&1
          done
          bad=0
        fi ;;
    esac
    state="net=$nt ims_pdn=$ims_up bad=$bad fixes=$fixes"
    if [ "$state" != "$last_state" ]; then
      last_state=$state
      echo "[$(date +%H:%M:%S)] $state" >>"$LOGDIR/watchdog.log"
    fi
  done
}

main() {
  log "=== service start (v3.0) ==="
  if ! is_mtk; then
    log "SKIP: non-MTK device ($(getprop ro.board.platform)/$(getprop ro.hardware)) - nothing to do"
    return 0
  fi
  wait_boot
  if ! wait_sim; then
    log "SKIP: no LOADED SIM, will not retry this boot"
    return 0
  fi
  env_guard
  ensure_apk
  configure
  log "=== setup done, watcher starts ==="
  watch_loop &
  log "=== service done (watcher pid $!) ==="
}

[ "${VOLTE_TEST:-0}" = 1 ] || main
