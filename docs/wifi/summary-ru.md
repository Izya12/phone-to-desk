# OnePlus 7 GM1901 — Wi-Fi: итог (RU)

Дата: 2026-11-21. Всё ниже — по фактам с этого аппарата (OBSERVED) и по исходникам именно
этого ядра (UPSTREAM). Эксперимент и две перезагрузки выполнены с разрешения владельца.

## 1. Итог: Wi-Fi работает и поднимается сам

Цепочка **MPSS → WLFW → `ath10k_snoc` → `wlan0` → DHCP → SSH по Wi-Fi** работает; после
перезагрузки всё поднимается **без ручных действий**, Bluetooth-клавиатура и мышь тоже
возвращаются сами.

Хронология загрузки (OBSERVED, финальный reboot):

| Время | Событие |
| --- | --- |
| 5.5 с | `remoteproc0: modem is available` |
| 9.2–9.7 с | `powering up modem` → `Booting fw image qcom/sm8150/oneplus7/modem.mdt` → `remote processor modem is now up` |
| 11.6 с | WLFW: `board_id 0xff`, `WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1` |
| 15.1 с | `wcn3990 hw1.0`, `firmware ver api 5 … non-bmi crc32 b3d4b790`, `htt-ver 3.70` |
| 18.9 с | `wlan0: associated` (5 ГГц), `Limiting TX power to 30 dBm` |
| 32 с | `rmtfs`, `networkmanager`, `wpa_supplicant` запущены; `wlan0` = 10.187.1.109/24, шлюз 10.187.1.1 |
| — | SSH по Wi-Fi с хоста работает; оба BT-HID устройства подключены |

Причина прошлых неудач подтверждена: не хватало **двух userspace-предпосылок**, а не прошивки,
драйвера или Device Tree:

1. `qcom_pd_mapper` (in-kernel pd-mapper; карта `msm/modem/wlan_pd` → `wlan/fw`);
2. `rmtfs` — даёт модему EFS/NV и **сам поднимает MPSS** (`rmtfs -s`).

`tqftpserv` уже работал и отдал модему `wlanmdsp.mbn`. Ядро и Device Tree не менялись;
`boot_a` = `8efce55f…3a3b` (перепроверено после обеих перезагрузок).

## 2. Измерения (OBSERVED, ограниченные)

| Параметр | 2.4 ГГц (`Izya12`) | 5 ГГц (`Izya12_5G`) |
| --- | --- | --- |
| Пинг до шлюза | 200/200, 0 % потерь, avg 71.6 мс (max 1796) | 400/400, 0 % потерь, avg 15.7 мс (max 83.6) |
| Скорость (dev→host) | 1.4 MiB/s | 23.6 / 26.1 / 27.8 MiB/s |
| После reboot | — | 25.1 / 24.5 / 20.9 MiB/s (3 × 50 MiB) |
| Ошибки счётчиков | — | `tx_errors=0 rx_errors=0` |
| Температура / батарея | — | 38.8 / 41.9 °C; 79 %, 24 °C |

Для работы выбирайте **5 ГГц**: на порядок быстрее и стабильнее по задержке. NetworkManager
настроен так, что `Izya12_5G` имеет приоритет, `Izya12` — резерв.

## 3. Bluetooth

После финальной перезагрузки: `hci0 UP RUNNING`, `errors:0`, **оба** устройства подключились
сами — `Bluetooth Keyboard` и `BT5.2 Mouse`; они оставались подключёнными через 3 × 50 MiB
трафика по Wi-Fi. Владелец подтвердил, что нажатие клавиши будит/переподключает клавиатуру.

Отдельно найдена и исправлена **давняя проблема образа** (не связанная с Wi-Fi): служба BlueZ
числилась в runlevel `default`, но OpenRC её при загрузке не запускал. Добавлен идемпотентный
хук `/etc/local.d/bluetooth-autostart.start` (`rc-service bluetooth start`, если не запущена);
после перезагрузки BlueZ поднимается сам. Первопричина (почему OpenRC проигнорировал запись
runlevel) осталась неисследованной — это не блокирует работу.

## 4. Что закреплено (всё обратимо, без прошивки/DT/разделов)

| Изменение | Назначение |
| --- | --- |
| `qcom_pd_mapper` в `/etc/modules` | карта PD/WLFW доступна с ранней загрузки |
| `rmtfs` → runlevel `default` | автозапуск модема (`-s -P -r`, NV только для чтения) |
| `tqftpserv` → `boot` (уже было) | отдача `wlanmdsp.mbn` модему |
| NM-профили `Izya12_5G` (приоритет 10) / `Izya12` (0) | автоподключение, 5 ГГц в приоритете |
| `/etc/local.d/bluetooth-autostart.start` | автозапуск BlueZ (обход проблемы образа) |

Wi-Fi-пароль хранится только в профиле NetworkManager (права `600`); в файлы проекта, логи,
отчёты и коммиты он не записывался.

## 5. Все 13 критериев приёмки — выполнены

1. Прошивка модема инициализируется — да; 2. WLFW доступен — да; 3. `ath10k_snoc` без fatal —
да; 4. `wlan0` появляется — да; 5. regulatory — наблюдается (`ath` берёт страну из EEPROM:
`US`, regdmn `0x3a`; cfg80211 `00`), связь разрешена; 6. скан — 20 SSID; 7. ассоциация — 2.4 и
5 ГГц; 8. DHCP — адрес/шлюз/DNS; 9. SSH по Wi-Fi независимо от USB — да; 10. стабильность под
нагрузкой — 0 % потерь, 20.9–27.8 MiB/s; 11. BT клавиатура+мышь — да, одновременно с Wi-Fi;
12. без падений MPSS/UFS и без внезапных reboot — да; 13. автопереподключение после reboot — да.

## 6. Безопасность (что не тронуто)

- Никакой записи в разделы: `boot_a`, `dtbo`, `modemst1/2`, `fsg`, `fsc`, `persist` не менялись.
  `rmtfs` работает с `-r`: разделы открываются только на чтение, записи модема идут в RAM-тень;
  `persist` не открывался.
- Device Tree не менялся; рабочий Bluetooth-узел (без GPIO46 wake IRQ) не тронут, GPIO46-проблема
  не возвращалась.
- `ath10k_snoc` не перепривязывался, `remoteproc0` вручную не перезапускался.
- `qcom,dload-mode` в DT уже был — перезагрузки с работающим модемом прошли без crashdump.

## 7. Необязательные улучшения на будущее

- Задать реальную страну владельца (сейчас `ath` использует EEPROM-страну `US`, cfg80211 — `00`,
  из-за чего при ассоциации есть сообщение `regulatory prevented using AP config, downgraded`);
  это уберёт downgrade и раскроет полные скорости 5 ГГц.
- Привязка заводского MAC из `persist` (сейчас MAC случайный — для SSH/DHCP это нормально).
- WoWLAN (пробуждение по Wi-Fi), установка `iw` для диагностики.
- Разобраться с debug-сообщением `chan info: invalid frequency 0 (idx 41 out of bounds)`
  (51 строка, влияния не замечено) и с первопричиной игнорирования BlueZ в runlevel.
- `rx_dropped` растёт от сканирования — нормально для станции.

## 8. Документы

- [current-state.md](current-state.md) — базовое состояние и отметка о результате
- [mpss-root-cause.md](mpss-root-cause.md) — где рвалась цепочка (этапы A–I)
- [qualcomm-dependency-chain.md](qualcomm-dependency-chain.md) — граф зависимостей и что здесь
  не требуется (userspace `qrtr-ns`/`pd-mapper`, WCNSS PIL, IPA и т.д.)
- [firmware-audit.md](firmware-audit.md), [wcn3990-board-data.md](wcn3990-board-data.md) — аудит
  прошивок; подтверждено `board_id 0xff` ⇒ имя `bus=snoc,qmi-board-id=ff` верное
- [reference-ports.md](reference-ports.md) — рабочий рецепт из портов OnePlus 7 / 7 Pro
- [deployment-plan.md](deployment-plan.md) — план, риски, откат и запись о выполнении (§11)
- [validation-plan.md](validation-plan.md) — критерии, результаты (§6), sign-off (§7)

Сырые данные: `artifacts/wifi/20261121-151417/` (preflight, bringup, verify, замеры, pre/post
reboot снимки), `artifacts/wifi/firmware-audit/`, `artifacts/wifi/reference-ports/`,
`docs/bringup-journal.md` (записи 15:25, 16:22, 16:31, 16:40).
