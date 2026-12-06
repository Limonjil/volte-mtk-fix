<div align="center">

# VoLTE / IMS auto-fix для MediaTek GSI

**VoLTE не работает на GSI, потому что MTK-стек ждёт трёх вещей из стока — APK, APN и пропсов.
Модуль делает их на каждой загрузке и честно пишет в лог, когда не может.**

![Android](https://img.shields.io/badge/Android-15%20%7C%2016%20%7C%2017-3DDC84?logo=android&logoColor=white)
![Root](https://img.shields.io/badge/root-Magisk%20%7C%20KernelSU%20%7C%20APatch-00A98F)
![Arch](https://img.shields.io/badge/arch-arm64-lightgrey)
![Module](https://img.shields.io/badge/module-v3.0-orange)
![Tests](https://img.shields.io/badge/tests-29%20passing-brightgreen)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

**Русский** · [English](README.en.md)

</div>

---

## Проблема

На стоке MediaTek VoLTE держится на трёх вещах, которых в GSI просто нет:

| Чего нет в GSI | Что происходит |
|---|---|
| IMS APK (`com.mediatek.ims`) не установлен | IMS-сервис не биндится, регистрации нет |
| APN `ims` не создан для активного оператора | IMS-PDN не поднимается |
| MTK-пропсов и SELinux-allow нет | стек считает VoLTE выключенным, APK не читает свои vendor-пропсы |

Плюс `persist.vendor.mtk_dynamic_ims_switch=1` — MTK сам решает, «можно ли IMS», и на GSI решает «нет».

## Что делает модуль

Два скрипта, никаких монтирований и патчей разделов — упасть в bootloop тут нечему.

```
post-fs-data.sh   (блокирующий, до zygote, укладывается в <1 с)
  ├─ устройство MTK?  → resetprop -p ×8 (те же, что на стоке)
  └─ SELinux: magiskpolicy → ksud → WARN в лог

service.sh        (late_start, после загрузки)
  ├─ ждём boot_completed и загруженный SIM
  ├─ env_guard    MTK? / 4K? / IMS-оверлей указывает на com.mediatek.ims?
  ├─ ensure_apk   APK нет и sha256 совпал → pm install -r -g
  ├─ ensure_ims_service → cmd phone ims set-ims-service com.mediatek.ims
  ├─ ensure_apn   content insert: ims / <carrier>
  ├─ set_vt       volte_vt_enabled=1
  ├─ configure    3 команды IMS (registration state и т.д.)
  └─ watch_loop   60 с; 3 подряд плохих пробы → reinit, max 3 за загрузку
```

**Пропсы** (`resetprop -p`, чтобы `uninstall.sh` мог убрать их с диска):

```
persist.dbg.volte_avail_ovr=1          persist.vendor.mtk_dynamic_ims_switch=0
persist.dbg.wfc_avail_ovr=1            persist.vendor.mtk.volte.enable=1
persist.dbg.allow_ims_off=0            persist.vendor.volte_support=1
persist.vendor.radio.ims.pdn.notify=1  persist.vendor.suppserv.query_volte_sub=1
```

**Вотчдог** — не «перезапускай IMS вечно», а «сделай 3 попытки и сдайся»:
3 подряд плохих пробы по 60 с → `cmd phone ims disable/enable`; после 3 ремонтов
пишет `giving up for this boot` и молчит до перезагрузки. Во время звонка не
трогает ничего. `kill -9` нет нигде.

## Установка

Скачай `volte_mtk_fix-v3.0.zip` из [Releases](../../releases) и поставь как обычный модуль:

| Менеджер | Как |
|---|---|
| **Magisk** | Модули → «Установить из хранилища» → zip → перезагрузка |
| **KernelSU** | Модули → «Установить» → zip → перезагрузка |
| **APatch** | Модули → «Установить» → zip → перезагрузка |
| **С ПК** | `adb push volte_mtk_fix-v3.0.zip /sdcard/Download/` затем `su -c 'magisk --install-module /sdcard/Download/volte_mtk_fix-v3.0.zip'` |

Перезагрузка обязательна: `post-fs-data.sh` работает только на загрузке.

## Проверка

```sh
# 1. Пропсы и SELinux применились?
su -c 'cat /data/adb/volte_mtk_fix/post-fs-data.log'
#   ждём: 8 строк "prop: ..." и "sepolicy: applied via magiskpolicy"
#   если "SKIP (non-MTK)" — устройство не MediaTek, модуль тут бесполезен

# 2. Сервис отработал?
su -c 'cat /data/adb/volte_mtk_fix/service.log'
#   ждём: apk present / apn present / ims-service slot 1 = com.mediatek.ims

# 3. IMS-PDN поднялся? (ключевая проверка)
dumpsys connectivity | grep -oE 'ni\{MOBILE\[[A-Z]+\] CONNECTED extra: [a-z]+\}'
#   ждём строку с extra: ims; только extra: mts — VoLTE нет

# 4. Есть живой SIP-сокет?
ss -tnp | grep :9900

# 5. Кто обслуживает IMS?
cmd phone ims get-ims-service -s 1 -d        # ждём com.mediatek.ims
```

## Удаление

Менеджер → удалить модуль → перезагрузка. `uninstall.sh` уберёт 8 пропсов с
диска, остановит вотчдог и удалит APK **только если модуль сам его ставил**
(маркер в `/data/adb/volte_mtk_fix/`). Логов и состояния не останется.

## Ограничения — честно

- **Проверено на железе только под Magisk** (31.1), Tecno KM6 / mt6789, GSI A15, 4K-страницы.
  KernelSU и APatch реализованы (детект, `ksud sepolicy`, пути), но руками не гонялись.
- **Android 16/17 и 16 KB-страницы — не проверены.** Скрипты не привязаны к версии SDK, но это гипотеза, а не факт.
- **IMS «умер» — только ребут.** Наблюдение за сутки: IMS-PDN пропадал 6 раз, три reinit не помогли,
  вотчдог сдался, и поднял IMS только ребут. Модуль это не лечит — он перестаёт долбить стек.
- **Оператор и SIM важнее модуля.** Если VoLTE не подключён у оператора — не заработает ничего.
- **APK — проприетарный MTK.** Лежит в модуле, чтобы он работал «из коробки»; лицензия GPL-3.0 на него не распространяется (см. `PROVENANCE.md`).

## Совместимость

| | Статус |
|---|---|
| MediaTek (mt67xx/mt68xx, `ro.board.platform=mt*`) | обязательно, иначе `SKIP` в логе |
| GSI, где IMS-оверлей указывает на `com.mediatek.ims` (phh `mtkims`) | обязательно |
| Magisk 26+ / KernelSU / APatch | Magisk проверен, остальные — по коду |
| Android 15 | проверено |
| Android 16, 17 | не проверено, скрипты не привязаны к версии SDK |
| arm64, 4 KB pages | проверено |
| 16 KB pages | не проверено |

## Структура

```
module/              то, что попадает в zip
  post-fs-data.sh    пропсы + SELinux (до zygote)
  service.sh         APK, IMS-сервис, APN, VT, вотчдог
  uninstall.sh       откат всех изменений
  sepolicy.rule      правило vendor_default_prop
  files/             com.mediatek.ims.apk (sha256-pinned)
tests/run.sh         29 проверок на заглушках, без телефона
build.sh             собирает dist/volte_mtk_fix-v<версия>.zip
TESTED.md            что и какой командой проверено на железе
CHANGELOG.md         что менялось и почему
PROVENANCE.md        откуда APK и что с его лицензией
```

## Сборка и тесты

```sh
sh tests/run.sh       # 29/29, ничего не трогает на телефоне
sh build.sh           # dist/volte_mtk_fix-v3.0.zip + SHA256SUMS
```

## Благодарности

Идея и пропсы — из тредов 4PDA по MTK-GSI; IMS-оверлей — phhusson (`mtkims`).
Отдельное спасибо независимому ревью, которое нашло в v2.0 вотчдог, убивавший
IMS каждые 3 минуты, — в v3.0 его больше нет.

## Лицензия

GPL-3.0 — см. [LICENSE](LICENSE). © 2026 Limonjil.

Лицензия распространяется на скрипты, `module.prop` и документацию. Она **не**
покрывает `module/files/com.mediatek.ims.apk`: это проприетарный файл MediaTek со
стоковой прошивки, он поставляется отдельным компонентом «как есть» — GPL-3.0
запрещает включать несвободный код в состав работы.
