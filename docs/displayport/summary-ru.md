# Итог Stage A: USB-C и USB-хост заработали; Stage B (DisplayPort) — следующий шаг

Дата: 21 ноября 2026. Выполнен **одобренный вами эксперимент Stage A** — одна
запись `boot_a` и одна перезагрузка. Больше никаких изменений на телефоне не
делалось: после загрузки только чтение по Wi-Fi SSH (ключ хоста закреплён,
`SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`).

## 1. Результат Stage A (OBSERVED, новый boot_id `ee8bbd5f…`)

| Критерий | Наблюдение | Итог |
|---|---|---|
| A1 загрузка/связь | новый boot_id, ядро `7.0.0-sm8150`, `wlan0 10.187.1.109`, SSH работает | **PASS** |
| A2 порт Type-C под управлением ОС | `/sys/class/typec/port0` и партнёр; `data_role=[host]`; PD 3.0; `vconn_source=yes`; ориентация reverse | **PASS** |
| A3 роль питания | телефон — PD **sink**, док — **source**; контракт 5 В/3 А; `regulator.usb_vbus=disabled` (телефон VBUS не подаёт) | **PASS** |
| A4 USB-хост | `xhci-hcd`, USB2-хаб `1a86:809d`, Ethernet `1a86:5394` (`cdc_ether`) | **PASS** |
| A5 регрессии | `mdss`/`mdss_dp` не тронуты; UFS G3; Wi-Fi; BT-клавиатура и мышь переподключились; ext4 rw | **PASS** |
| A6 зарядка (отдельно) | батарея **заряжается** ≈+0.5 А, 61 % → 64 %, charger `online=1`, ~4.54 В | **PASS (бонус)** |

Ключевое из журнала TCPM: порт работает как DRP, обнаружил Rp у дока, встал в
режим **sink**, договорился по PD на 5 В/3 А, затем выполнил **VCONN_SWAP** и
**DR_SWAP** — телефон стал USB-хостом, док — устройством. То есть это
**самопитающийся USB-C док**, который отдаёт питание телефону; наш путь
«телефон подаёт VBUS» не понадобился (регулятор в DT есть, но выключен).

## 2. Идентификация дока (OBSERVED)

* PD identity: VID `0x35a3`, PID `0x0000`, bcdDevice `0x0306`;
  product type `ama` = **Alternate Mode Adapter** (это тип продукта PD, не
  аудио-аксессуар).
* **DisplayPort Alternate Mode обнаружен**: SVID `0xff01`, mode 1,
  VDO `0x00000c05` (sink UFP_D, pin assignments **C и D**), но
  `active = no`.
* USB: хаб `1a86:809d` (USB 2.0), Ethernet `1a86:5394`; линк Ethernet — без
  кабеля (`NO-CARRIER`).
* `active=no` объясняется точно: драйвер `typec_displayport` может войти в
  режим только при наличии **connector-side** узла `altmodes/displayport` в DT.
  В Stage A его нет — драйвер загружен по SVID, но не привязан, Enter Mode
  не отправлялся.

## 3. Что сейчас с дисплеем (не менялось)

`/dev/dri` нет, `/sys/class/drm` — только `version`, `mdss`/`mdss_dp` всё ещё
`disabled`, HDMI-монитор сигнала не получает. Это ожидаемо: Stage A намеренно
не включал MDSS/DP. Внутренний экран — simple-framebuffer загрузчика.

## 4. Текущая установленная база

| Артефакт | Размер | SHA-256 |
|---|---|---|
| Stage A boot-образ (сейчас в `boot_a`) | 27 570 176 B | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` |
| Stage A DTB внутри него | 99 165 B | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |
| `/sys/firmware/fdt` этого бута | 101 342 B | `808e2946…5f79` (отличается от DTB только 6 boot-fixup-свойствами ядра) |
| Production-образ для отката (на телефоне) | 27 566 080 B | `8efce55f…3a3b` |
| Android-era rollback | — | `470b3301…3e1d` |

Изменения Stage A (для протокола): 6 новых узлов (поддерево `connector` для
PM8150B TCPC) + 10 свойств; UFS и Bluetooth сохранены побайтово (проверено до
записи). Диффы и отчёт проверки — в
`artifacts/displayport/20261121-1640/candidate-stage-a/`.

## 5. Следующий шаг — Stage B (DisplayPort), требует отдельного одобрения

Док сам подтвердил DP Alt Mode. Для появления картинки нужно добавить в DT
(тем же libfdt-методом, из **установленного** Stage A DTB):

1. FSA4480 (i2c4/`0x42`/GPIO100, SBU-мукс) и порт `port@2` коннектора;
2. `altmodes/displayport` (svid `0xff01`, vdo `0x1c46`) — совместимость с VDO
   дока `0x0c05` проверена статически: пересечение pin assignments `0x0c` (C/D);
3. `mdss` + `mdss_dp` + `data-lanes = <0 1>` (2 линии HBR2); HPD-мост появится
   за счёт уже зарегистрированного PM8150B TCPC, AUX-мост — QMP PHY;
4. ожидаемая цепочка: `port0-partner.0 active=yes` → `/dev/dri/card0` →
   `card0-DP-1 connected` → EDID → режимы → (отдельное одобрение) тест-картинка.

Ограничения те же: меняется только `boot_a`, ядро/initramfs/cmdline не трогаем,
при неудаче — откат на production-образ `8efce55f…` одной командой. Анти-петля:
один эксперимент Stage B, без автоматического «v3».

## 6. Риски

* Включение MDSS уберёт simple-framebuffer с внутреннего экрана — ожидаемо,
  телефон headless, SSH независим.
* FSA4480/i2c4 может не подняться (GENI FIFO/DMA) — есть документированный
  запасной рецепт (убрать `dmas`/`dma-names` у i2c4).
* Если `active` останется `no` или не появится EDID — собираем логи TCPM/
  alt-mode/AUX и не пересобираем вслепую.
* Максимум 2 аппаратных эксперимента на нерешённую причину; повтор — только
  после разбора доказательств.

## 7. Что нужно от вас

**Сейчас — ничего прошивать не нужно.** Следующее действие: я офлайн готовлю
кандидат Stage B (DTB + boot-образ + отчёт проверок и хеши) и приношу вам на
одобрение точные команды, эффект, откат и SHA-256 — как в Stage A. Без
отдельного «да» запись в `boot_a` и ребут не выполняются.

Если хотите остановиться на достигнутом (USB-хост + зарядка от дока работают),
Stage B можно не запускать — текущее состояние уже проверено и откатываемо.

## 8. Документы и доказательства

`docs/displayport/`: `current-dock-state.md` (результат Stage A),
`root-cause-analysis.md` (оба блокера), `proposed-fix.md` (Stage A + дизайн
Stage B), `validation-plan.md` (запись Stage A и гейты Stage B),
`gm1901-hardware-topology.md`, `kernel-capability-audit.md`,
`reference-comparison.md`, `summary-ru.md`.
Сырые данные: `artifacts/displayport/20261121-1640/` (`stageA-observation-1…9.txt`,
`stageA-tcpm-log.txt`, `stageA-dmesg.txt`, `stageA-result-snapshot.txt`,
`SHA256SUMS`).
