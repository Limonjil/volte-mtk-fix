# Changelog

## Лицензия (2026-12-06)

- `LICENSE`: MIT → GPL-3.0, канонический текст с gnu.org
  (sha256 `3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986`).
- Бейджи и разделы «Лицензия» в `README.md` / `README.en.md`, `PROVENANCE.md`
  обновлены.
- APK остаётся проприетарным компонентом: GPL-3.0 его не покрывает и не может
  покрывать — см. `PROVENANCE.md`.
- Код модуля не менялся, версия остаётся v3.0; релиз v3.0 не пересобирался.

## v3.0 (2026-11-04) — правки по независимому ревью

Ревью: `review/20261104-0302/REPORT.md`. Ниже — что изменилось и какая находка
этим закрыта.

### SELinux
- `sepolicy.rule`: убрана точка с запятой — файл больше не мёртв (F-001).
- `post-fs-data.sh`: инструмент ищется по списку (`magiskpolicy` в PATH →
  `/data/adb/magisk/magiskpolicy` → `/data/adb/ap/bin/magiskpolicy`), затем
  `ksud sepolicy patch`; если нет ничего — `WARN: sepolicy skipped` в лог.
  Успех определяется по тексту вывода, а не по `$?` (F-001).

### Boot-стадия
- `system.prop` удалён: 8 `persist.*`-пропсов ставятся в `post-fs-data.sh` через
  `resetprop -p` и **только на MTK**, иначе `props: SKIP` (F-006).
- Логи: `umask 077`, каталог 0700, файлы 0600 (F-017).

### Установка payload
- Пин sha256 (`APK_SHA`) — чужой/битый APK не ставится (F-014).
- Проверка кода возврата `pm install` и слова `Success` вместо безусловного
  «installed»; `-d` убран (F-005).
- Маркер `installed_by_module`, флаг `install_failed` (без повторов до
  переустановки модуля), staging-файл удаляется (F-003).
- После установки проверяется/выставляется IMS-сервис через
  `cmd phone ims set-ims-service` + верификация `get-ims-service` (F-004).
- Env-guard: `PAGE_SIZE` (16K → WARN), текущий IMS-сервис пишется в лог (F-008, F-009).

### Вотчдог
- Убраны `last_soft/last_hard` с кулдауном 22 с (баг F-002), `kill -9` удалён
  полностью, потолок 3 починки за загрузку, 3 подряд плохих пробы, `dumpsys`
  только на LTE и не чаще 60 с, при `mCallState=1/2` IMS не трогается,
  после лимита — `giving up for this boot` (F-002, F-011).
- Реакция на смену SIM/PLMN (F-010), слоты берутся из `gsm.sim.state` (F-020).
- `watchdog.log` пишется только при изменении состояния — ротатор больше не
  уничтожает историю.

### Удаление
- `resetprop -p --delete` для всех 8 ключей вместо `--delete` без `-p` и
  хардкода `dynamic_ims_switch=1` (F-003, F-016).
- `pm uninstall com.mediatek.ims` только при маркере и только если пакет в
  `/data/app`; иначе `NOTE` (F-003).
- Мёртвый `content delete/update` из boot-стадии убран, остаток APN описан явно.

### Репозиторий и релиз
- Удалены `tools/cc.p12` (ключ с паролем в README) и готовый к установке мёртвый
  `cc_patch_25702.zip`; остальная ветка CarrierConfig — в `attic/` (F-012, F-021).
- Из `backup/props_before.txt` вычищены serialno/preiccid/хэш ICCID (F-013).
- `build.sh` + `dist/SHA256SUMS`, `PROVENANCE.md`, `LICENSE`, этот CHANGELOG (F-014).
- README переписан: три пути установки, реальные команды проверки, ограничения
  (F-015, F-019).
- `tests/run.sh` — 29 проверок на заглушках без устройства.

### Не исправлено (осознанно)
- `mount`/`system/` не добавлены — модуль ничего не монтирует, поэтому не
  зависит от метамодуля KernelSU.
- APK targetSdk 33 и проприетарность — пересобрать нельзя, см. `PROVENANCE.md`.
- `mtk.volte.enable` вендор перезаписывает на `3` (VoLTE+ViLTE) — значение модуля
  всё равно применяется раньше и это скорее плюс; поведение описано в README.
