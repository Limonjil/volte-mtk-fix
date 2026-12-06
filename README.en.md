<div align="center">

# VoLTE / IMS auto-fix for MediaTek GSIs

**VoLTE does not work on a GSI because the MediaTek stack expects three things from
stock firmware — an APK, an APN and a handful of props. This module recreates them on
every boot, and says so in the log when it cannot.**

![Android](https://img.shields.io/badge/Android-15%20%7C%2016%20%7C%2017-3DDC84?logo=android&logoColor=white)
![Root](https://img.shields.io/badge/root-Magisk%20%7C%20KernelSU%20%7C%20APatch-00A98F)
![Arch](https://img.shields.io/badge/arch-arm64-lightgrey)
![Module](https://img.shields.io/badge/module-v3.0-orange)
![Tests](https://img.shields.io/badge/tests-29%20passing-brightgreen)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

[Русский](README.md) · **English**

</div>

---

## The problem

On stock MediaTek firmware VoLTE rests on three things a GSI simply does not have:

| Missing on a GSI | What happens |
|---|---|
| IMS APK (`com.mediatek.ims`) not installed | the IMS service never binds, no registration |
| `ims` APN not created for the active carrier | the IMS PDN never comes up |
| MTK props and SELinux allows absent | the stack treats VoLTE as disabled, the APK cannot read its own vendor props |

On top of that, `persist.vendor.mtk_dynamic_ims_switch=1` lets MTK decide whether IMS
is allowed — and on a GSI it decides "no".

## What the module does

Two scripts, no mounts, no partition patches — there is nothing here that can bootloop.

```
post-fs-data.sh   (blocking, before zygote, well under 1 s)
  ├─ MediaTek?  → resetprop -p ×8 (the same props stock uses)
  └─ SELinux: magiskpolicy → ksud → WARN in the log

service.sh        (late_start, after boot)
  ├─ wait for boot_completed and a loaded SIM
  ├─ env_guard    MTK? / 4K? / does the IMS overlay point at com.mediatek.ims?
  ├─ ensure_apk   absent and sha256 matches → pm install -r -g
  ├─ ensure_ims_service → cmd phone ims set-ims-service com.mediatek.ims
  ├─ ensure_apn   content insert: ims / <carrier>
  ├─ set_vt       volte_vt_enabled=1
  ├─ configure    3 IMS commands (registration state, ...)
  └─ watch_loop   every 60 s; 3 bad probes in a row → reinit, max 3 per boot
```

**Props** (`resetprop -p`, so `uninstall.sh` can delete them from storage):

```
persist.dbg.volte_avail_ovr=1          persist.vendor.mtk_dynamic_ims_switch=0
persist.dbg.wfc_avail_ovr=1            persist.vendor.mtk.volte.enable=1
persist.dbg.allow_ims_off=0            persist.vendor.volte_support=1
persist.vendor.radio.ims.pdn.notify=1  persist.vendor.suppserv.query_volte_sub=1
```

**Watchdog** — not "restart IMS forever", but "try three times and give up":
3 consecutive bad 60 s probes → `cmd phone ims disable/enable`; after 3 repairs it
logs `giving up for this boot` and stays quiet until reboot. It touches nothing while
a call is active. There is no `kill -9` anywhere.

## Install

Grab `volte_mtk_fix-v3.0.zip` from [Releases](../../releases) and install it like any module:

| Manager | How |
|---|---|
| **Magisk** | Modules → Install from storage → zip → reboot |
| **KernelSU** | Modules → Install → zip → reboot |
| **APatch** | Modules → Install → zip → reboot |
| **From a PC** | `adb push volte_mtk_fix-v3.0.zip /sdcard/Download/` then `su -c 'magisk --install-module /sdcard/Download/volte_mtk_fix-v3.0.zip'` |

A reboot is required: `post-fs-data.sh` only runs at boot.

## Verify

```sh
# 1. Did the props and SELinux apply?
su -c 'cat /data/adb/volte_mtk_fix/post-fs-data.log'
#   expect 8 "prop: ..." lines and "sepolicy: applied via magiskpolicy"
#   "SKIP (non-MTK)" means the device is not MediaTek and this module is useless there

# 2. Did the service run?
su -c 'cat /data/adb/volte_mtk_fix/service.log'
#   expect: apk present / apn present / ims-service slot 1 = com.mediatek.ims

# 3. Is the IMS PDN up? (the decisive check)
dumpsys connectivity | grep -oE 'ni\{MOBILE\[[A-Z]+\] CONNECTED extra: [a-z]+\}'
#   a line with extra: ims means VoLTE works; only extra: mts means it does not

# 4. Is there a live SIP socket?
ss -tnp | grep :9900

# 5. Who serves IMS?
cmd phone ims get-ims-service -s 1 -d        # expect com.mediatek.ims
```

## Uninstall

Manager → remove module → reboot. `uninstall.sh` deletes the 8 props from storage,
stops the watchdog and removes the APK **only if the module installed it** (marker in
`/data/adb/volte_mtk_fix/`). No logs or state are left behind.

## Limitations — honestly

- **Verified on hardware under Magisk only** (31.1), Tecno KM6 / mt6789, GSI A15, 4 KB pages.
  KernelSU and APatch paths exist (detection, `ksud sepolicy`, tool paths) but were never run on a device.
- **Android 16/17 and 16 KB pages are untested.** The scripts avoid SDK checks, but that is a hypothesis, not a fact.
- **Once IMS dies, only a reboot revives it.** A day-long observation: the IMS PDN dropped 6 times, three
  reinits did not help, the watchdog gave up, and only a reboot brought IMS back. The module does not fix
  that — it stops hammering the stack.
- **Your carrier matters more than the module.** If VoLTE is not provisioned on the SIM, nothing here helps.
- **The APK is proprietary MTK code.** It is bundled so the module works out of the box; the GPL-3.0 license does
  not cover it (see `PROVENANCE.md`).

## Compatibility

| | Status |
|---|---|
| MediaTek (mt67xx/mt68xx, `ro.board.platform=mt*`) | required, otherwise `SKIP` in the log |
| GSI whose IMS overlay points at `com.mediatek.ims` (phh `mtkims`) | required |
| Magisk 26+ / KernelSU / APatch | Magisk verified, the rest by code inspection |
| Android 15 | verified |
| Android 16, 17 | untested, scripts are version-agnostic |
| arm64, 4 KB pages | verified |
| 16 KB pages | untested |

## Layout

```
module/              what goes into the zip
  post-fs-data.sh    props + SELinux (before zygote)
  service.sh         APK, IMS service, APN, VT, watchdog
  uninstall.sh       reverts every change
  sepolicy.rule      vendor_default_prop rule
  files/             com.mediatek.ims.apk (sha256-pinned)
tests/run.sh         29 stubbed checks, no phone needed
build.sh             builds dist/volte_mtk_fix-v<version>.zip
TESTED.md            what was verified on hardware, and with which command
CHANGELOG.md         what changed and why
PROVENANCE.md        where the APK came from and what its license is
```

## Build and test

```sh
sh tests/run.sh       # 29/29, touches nothing on the phone
sh build.sh           # dist/volte_mtk_fix-v3.0.zip + SHA256SUMS
```

## Credits

Props and the idea come from the 4PDA MTK-GSI threads; the IMS overlay is phhusson's
(`mtkims`). Thanks to the independent review that caught v2.0's watchdog killing IMS
every three minutes — it is gone in v3.0.

## License

GPL-3.0 — see [LICENSE](LICENSE). © 2026 Limonjil.

It covers the scripts, `module.prop` and the documentation. It does **not** cover
`module/files/com.mediatek.ims.apk`: that is a proprietary MediaTek file from stock
firmware, shipped as a separate component "as is" — GPL-3.0 forbids distributing
non-free code as part of the work.
