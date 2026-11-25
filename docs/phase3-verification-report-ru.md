# Отчёт: дополнительная проверка перед установкой — все обязательные пункты PASS

Дата: 20.11.2026. Объём: пять обязательных проверок запроса. Ничего не
пересобиралось, образы не изменялись, flash/erase/format/смена слота/тесты
загрузки и recovery **не выполнялись**. Хеши образов на месте.

Подробный английский отчёт с доказательствами:
[phase3-boot-path-verification.md](phase3-boot-path-verification.md).

## Итоговая таблица

| # | Проверка | Результат | Ключевое доказательство |
|---|---|---|---|
| 1 | Ранний монтаж rootfs (loop, GPT, UFS, ext4, `losetup --sector-size`, UUID) | **PASS** | конфиг извлечён **из собранного ядра** (CONFIG_IKCONFIG, 252 775 Б): `BLK_DEV_LOOP=y`, `LOOP_MIN_COUNT=8`, `EFI_PARTITION=y`, `SCSI_UFS_QCOM=y`, `EXT4_FS=y`, `EXT4_USE_FOR_EXT2=y`; loop встроен → loop.ko не нужен; в финальном initramfs есть фикс `modprobe loop 2>/dev/null || true`; `losetup` = util-linux 2.42.4 с `-b/--sector-size`, `-P/--partscan`, `--direct-io`; UUID в cmdline = UUID в ext-superblock образа; оффлайн-симуляция с точными аргументами |
| 2 | Разбиение большого образа fastboot на чанки | **PASS** | клиент 37.0.0-14910828, в бинарнике есть реализация resparse и динамическое сообщение `Sending sparse '%s' %zu/%zu`; образ 1 357 905 920 Б > `max-download-size` 805 306 368 Б → минимум 2 чанка, **точное N вычисляется в рантайме, не фиксируется** |
| 3 | Windows NCM и путь восстановления | **PASS** | Windows 11 10.0.26300: встроенные `usbncm.inf`/`usbncmum.inf` соответствуют `USB\Class_02&SubClass_0d&Prot_00`, описание «UsbNcm Host Device»; RNDIS-фолбэк есть; LineageOS A/B: recovery — это `boot.img`, официально `fastboot flash boot boot.img` → Recovery в меню → Format data → sideload; тестируемое/нетестируемое разделено |
| 4 | Размер хранилища | **PASS** | автоматическое расширение: initramfs вызывает `resize_root_partition` (subpartition-ветка: `parted -f -s <loop> resizepart 2 100%`) и `resize_root_filesystem` (`resize2fs`), обе утилиты есть; оффлайн-симуляция: раздел 845 152 256 → **243 049 881 600 Б**, ext4 вырастает |

## Детали

**1. Ранний монтаж.** Проверялись именно конечные артефакты: встроенный конфиг
ядра из `Image` внутри `boot.img` (`reports/kernel-config-embedded.txt`) и
финальный initramfs `6559c500…` из того же файла. Loop встроен в ядро —
модульный сценарий неприменим, `loop.ko` не нужен (в initramfs только 3
модуля: evdev/uinput/xfs). GPT-сканер (`EFI_PARTITION`) и драйвер UFS
(`SCSI_UFS_QCOM`) встроены, ext4 встроен (+`EXT4_USE_FOR_EXT2` для ext2 бут-
раздела) — всё доступно на стадии initramfs. `losetup` из initramfs — util-linux
2.42.4, поддерживает ровно те аргументы, что использует `mount_subpartitions`.
Симуляция на копии: образ, размещённый в «userdata» размером 243 561 607 168 Б,
даёт `p1` 503 316 480 Б и `p2` 845 152 256 Б — идентично реальному образу.

**2. Fastboot.** В установленном клиенте присутствуют строки
`Sending sparse '%s' %zu/%zu (%u KB)`, `Failed to resparse data for partition`,
`sparse limit`, `Failed to compute resparse boundaries` — то есть
клиентское разбиение включено, число чанков динамическое. Политика изменена:
**при любой ошибке транспорта — СТОП и переоценка состояния, без
автоматических повторов незавершённой записи.**

**3. Recovery/USB.** Драйвер NCM в Windows 11 есть (встроенный), адаптер
ожидается с описанием «UsbNcm Host Device»; как искать: `Get-NetAdapter`,
`Get-PnpDevice -Class Net`, `ipconfig /all`; хост должен получить
172.16.42.2 по DHCP, телефон — 172.16.42.1. Подготовлен вариант с Linux-хостом
(Linux-ПК или live-USB; WSL2+usbipd-win — как второй вариант, не установлен,
UNTESTED). Официальная процедура LineageOS для этой A/B модели подтверждена по
сохранённой wiki-странице; наши операции с recovery помечены UNTESTED, тест не
выполнялся.

**4. Хранилище.** 806 МиБ rootfs расширяется автоматически при первой загрузке
через initramfs (ветка для вложенного GPT). Оффлайн проверено: раздел
увеличивается до 243 049 881 600 Б, `resize2fs` растягивает ext4 (тест на 8 ГиБ:
806 МиБ → 1 972 219 × 4 КиБ блоков). Первая загрузка может быть дольше —
не выключать. Проверка после загрузки: `df -h /`, `cat /proc/partitions`,
`dmesg | grep -iE "subpartition|Resize root"`.

## Остаточные UNVERIFIED (не блокируют)

* фактический размер логического сектора UFS на этом экземпляре — Android-shell
  его прочитать не даёт (SELinux); значение 4096 задано upstream и
  подтверждается при первой загрузке через dmesg; при ошибке сбой будет
  явным (`ERROR: failed to mount subpartitions!`);
* реальное появление NCM-адаптера на Windows и все операции recovery —
  проверяются при выполнении только после отдельного разрешения.

## Статус

Все обязательные проверки — **PASS**, пересборка не требуется, хеши образов
(`oneplus-guacamoleb.img e15704ed…`, `boot.img 220cb07f…`) не изменились.
Готовность к ранее задокументированной точной upstream-последовательности
установки подтверждена. **По-прежнему стоим на шлюзе авторизации: ни одна
разрушительная команда не выполнялась и не авторизована.**
