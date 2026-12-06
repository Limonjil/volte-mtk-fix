# TESTED — чем именно подтверждено (v3.0)

Устройство: Tecno KM6 (`mt6789`), GSI LineageOS/phh, Android 15 (SDK 35),
SELinux Enforcing, `PAGE_SIZE=4096`, Magisk `31.1:MAGISK:R`.
Время ниже — как на устройстве (`+03:00`). Host-часы расходятся с телефоном,
поэтому даты в отчётах ревью и здесь не совпадают.

## 1. Тесты без устройства

```
$ sh tests/run.sh
...
ALL TESTS PASSED        # 29 проверок: getprop/resetprop/content/pm/cmd/dumpsys на заглушках
```

Покрыто: выбор policy-инструмента (magiskpolicy / ksud / ничего), MTK-гейт пропсов,
8 `resetprop -p --delete`, `pm uninstall` только по маркеру, решение вотчдога
(none/repair/give_up, сброс на не-LTE, потолок), статические проверки (нет `;`,
нет `system.prop`, нет `kill -9`, dumpsys за гейтом).

## 2. Сборка

```
$ sh build.sh
built: dist/volte_mtk_fix-v3.0.zip
sha256: 9985f7e8f9ad9a082d7d42960abb0c693831e582aaaa15035a4503f434f0e7dc
  7712039  files/com.mediatek.ims.apk
      518  module.prop
     2539  post-fs-data.sh
      590  sepolicy.rule
     8891  service.sh
     2602  uninstall.sh
```
Zip = ровно содержимое `module/`, без `system.prop`, без `attic/`, без тестов.

## 3. Установка

```
$ adb shell "su -c 'magisk --install-module /sdcard/Download/volte_mtk_fix-v3.0.zip'"
- Extracting module files
- Installing custom sepolicy rules
- Done
```

`/data/adb/modules/volte_mtk_fix/`: `module.prop`, `post-fs-data.sh`,
`sepolicy.rule`, `service.sh`, `uninstall.sh`, `files/` — `system.prop` нет,
маркера `update` нет, `module.prop` = `version=v3.0`, `author=Limonjil`.

## 4. post-fs-data (после ребута)

```
[03:49:56] prop: persist.dbg.volte_avail_ovr=1
[03:49:56] prop: persist.dbg.wfc_avail_ovr=1
[03:49:56] prop: persist.dbg.allow_ims_off=0
[03:49:56] prop: persist.vendor.mtk_dynamic_ims_switch=0
[03:49:56] prop: persist.vendor.mtk.volte.enable=1
[03:49:56] prop: persist.vendor.volte_support=1
[03:49:56] prop: persist.vendor.radio.ims.pdn.notify=1
[03:49:56] prop: persist.vendor.suppserv.query_volte_sub=1
[03:49:56] props: applied (MTK mt6789)
[03:49:56] sepolicy: applied via magiskpolicy: allow radio vendor_mtk_ims_prop file { read open getattr map }
[03:49:57] sepolicy: applied via magiskpolicy: allow radio vendor_mtk_ims_eims_pdn_prop file { read open getattr map }
[03:49:57] post-fs-data done (policy tool: magiskpolicy)
```
Это лог первой загрузки после установки v3.0 (03:49). На следующей загрузке
(03:52) структура та же: 8/8 пропсов, 2/2 правила, ни одного WARN.

Отдельно проверено, что `sepolicy.rule` больше не мёртв:
`magiskpolicy --print-rules | grep -c "allow radio vendor_default_prop"` = 1.

## 5. service.sh

```
=== service start (v3.0) ===
boot_completed=1 after 16s
env: device IMS service = com.mediatek.ims (slot 1)
apk: com.mediatek.ims present
apn: 'ims' already present for 25702
vt: volte_vt_enabled=1 (sub _id=1)
ims-service: slot 1 = com.mediatek.ims
=== setup done, watcher starts ===
=== service done (watcher pid 3524) ===
```

Вотчдог: `base`-проба на 20-й секунде дала `bad=1`, на 40-й — `ims_pdn=1 bad=0`.
Ремонта не было (`fixes=0`), `kill` в логе v3 отсутствует (`grep -c` = 0).
Повторная конфигурация после старта не срабатывает (инициализирован `last_cfg`).

## 6. VoLTE живьём (03:58)

```
ni{MOBILE[LTE] CONNECTED extra: ims}
ESTAB 0 0 [fd00:0:39:8e9e:0:24:cc6f:1b01]:50022  [fdfb:3b3a:6fad:1202::b9]:9900  users:(("volte_stack",pid=1977,fd=19))
cmd phone ims get-ims-service -s 1 -d  ->  com.mediatek.ims
CallWaitingCtrl: [1] setImsRegistrationState prev=true, new=true
ps: com.mediatek.ims (4272), volte_stack (1977), volte_ua (1982)
```
APN в стеке: `MTS BY IMS`, state CONNECTED, netId 101, LTE,
PcscfAddresses `::b9` и `::39` — сокет идёт на `::b9`.

## 7. Права и секреты

Каталог `/data/adb/volte_mtk_fix` — `drwx------`, `post-fs-data.log`,
`service.log`, `watchdog.log` — `-rw-------`.
`tools/cc.p12` и `carrierconfig-patch/cc_patch_25702.zip` удалены;
из `backup/props_before.txt` вычищены `ro.serialno`, `ro.boot.serialno`,
`gsm.sim.preiccid_1`, `persist.vendor.radio.ss.hashed_last_iccid2`.

## 8. `resetprop -p --delete` на живой Magisk 31.1

Это ядро `uninstall.sh`, и оно проверено на устройстве одноразовым ключом:

```
$ resetprop -p persist.test.volte_dummy 1 ; getprop persist.test.volte_dummy
rc=0 / 1
$ strings /data/property/persistent_properties | grep -c persist.test.volte_dummy
1                       # ключ реально лёг на диск
$ resetprop -p --delete persist.test.volte_dummy
rc=0
$ getprop persist.test.volte_dummy               # пусто
$ strings /data/property/persistent_properties | grep -c persist.test.volte_dummy
0                       # и с диска удалён
```

Важно: без префикса `persist.` (имя `test.volte.dummy`) значение в файл не
попадает вообще — проверять надо именно `persist.*`.

## 8b. Реальный отказ IMS (сутки на v3.0)

IMS-PDN пропадал несколько раз (11:53, 14:51, 17:15, 22:10, 22:15, 22:35).
Вотчдог v3.0 отработал ровно как задумано:

```
[22:10:11] watcher: no IMS PDN on LTE for 3 probes -> reinit #1
[22:15:50] ... reinit #2
[22:35:14] ... reinit #3
[22:46:42] watcher: giving up for this boot after 3 repairs (bad=3)
```

Ни одного `kill`, после потолка — тишина до перезагрузки. То есть «IMS не
поднимается без ребута» подтвердилось и на v3.0, но петли убийств больше нет:
модуль честно сдаётся и пишет об этом одной строкой.

## Что НЕ проверено на железе

| Путь | Почему | Чем рискованно |
|---|---|---|
| `uninstall.sh` целиком (цикл «удалить → ребут») | сквозной цикл не запускался | механизм `resetprop -p --delete` проверен на живой Magisk (§8); не проверены только `pkill` вотчдога и `pm uninstall` по маркеру |
| Ветка установки APK (`ensure_apk` → `pm install`) | пакет уже стоял, ветка не исполнялась ни разу (в v2.0 тоже) | на чистой GSI может дать `INSTALL_FAILED_SHARED_USER_INCOMPATIBLE` (у `com.android.phone` другая подпись) |
| Ветка `content insert` для APN | APN `ims` уже был в базе | формат bind-полей проверен только кодом |
| `set-ims-service` (запись) | сервис уже указывал на `com.mediatek.ims` через RRO | на AOSP-GSI без RRO поведение неизвестно |
| KernelSU / APatch | нет устройств | стадия `service.sh` и `ksud sepolicy patch` — только по документации |
| Android 16/17, 16 KB pages | нет устройств | модуль пишет WARN/SKIP, но не гарантирует работу |
| Реальный VoLTE-вызов | нужен звонок | регистрация и SIP есть, INVITE→200 OK не проверялись |
