# GATE 1 — отчёт о готовности к передаче (финальное ревью безопасности)

Дата: 2026-11-23 (Asia/Yekaterinburg). Режим: **офлайн-ревью, кода, документации и
тестов на одноразовой локальной ext4; телефон не использовался для записи**.
Gate 1 **не авторизован и не выполнялся**: на устройстве не создано ни одного
файла/каталога, ничего не передавалось, нет reboot/flash/смены слотов.
Устройство после ревью: `/var/lib/debian` отсутствует, `losetup -a` — только
`loop0`, `df -B1 /` = 1 758 375 936 занято / 222 246 035 456 доступно (как до
сессии), slot A, батарея 89 %.

## 1. Точные проверенные компоненты

**Инструмент передачи/публикации** — `tools/debian-migration/gate1/sparse_transfer.py`:
- `scan_image` — один проход по замороженному образу: полный SHA-256 + карта
  ненулевых чанков (543 из 8192; к передаче 569 376 768 B);
- `preflight_remote` — read-only: свободное место/резерв (44 GiB + 2 GiB),
  `python3`, `os.pread`, `O_NOFOLLOW`, `renameat2(RENAME_NOREPLACE)` (проба
  syscall 276), отсутствие финального пути, `staging` существует/записываем/
  не симлинк, родитель финала не симлинк, та же ФС;
- `transfer` — SSH-поток, обработка BrokenPipe (обрыв SSH), проверка
  `RECEIVER-OK <sha> <size> <blocks> <written>`, отказ без публикации при любом
  расхождении;
- `publish_remote` — отдельный привилегированный шаг через `ssh -t` + `sudo`
  (пароль вводится владельцем на TTY), запускает встроенный `PUBLISH`;
- `verify_remote` — read-only проверка финального состояния;
- `--simulate-local` — офлайн-самопроверка на реальном образе (без SSH).

**Встроенный receiver** (`RECEIVER`): unprivileged `pmos`; `O_CREAT|O_EXCL|
O_NOFOLLOW`, `ftruncate(8 GiB)`, запись только ненулевых чанков (`lseek`+
`write` с циклом на короткие записи), `fstat` regular/size, `fsync` файла и
каталога, полный SHA-256 **всего файла** с повторной проверкой inode, чтобы
исключить подмену во время хэширования.

**Встроенный publisher** (`PUBLISH`): root; `renameat2` через libc-символ или
`syscall(276)` (aarch64); `RENAME_NOREPLACE`; `O_NOFOLLOW`; `fchown/fchmod`
через открытый fd; полный SHA-256 через fd; финальные проверки
size/inode/uid/gid/mode.

**Вспомогательные компоненты**: `SETUP_SCRIPT` (0755/0750, `pmos:pmos`),
`RENAMEAT2_PROBE`, `lab/review-publish-tests.sh` (42 атаки/сбоя на
privileged-контейнере, одноразовая ext4), `lab/lab-sparse-transfer.sh`
(разреженность/ENOSPC/прерывания), `gate1-atomic-transfer-procedure.md`,
`gate1-preflight-report-ru.md`, исправления `rootfs-storage-plan.md` §5/§7.9/§8/
§11.2/§11.3, `gate0-documentation-corrections-20261123.md` §5.
Отдельно проверена командная строка замороженного boot-образа:
`panic=30` присутствует, `rdinit=/init.debian` присутствует, **`init=` в
cmdline заголовка отсутствует** (`bootimg-cmdline-audit-20261123.txt`).

## 2. Защита публикации и symlink-гонок

- **staging** создаётся только владельцем (`--setup`): `/var/lib/debian` 0755
  root:root, `/var/lib/debian/staging` 0750 `pmos:pmos`; `pmos` не может писать
  в `/var/lib` вообще.
- **Никакой перезаписи**: receiver открывает файл `O_EXCL|O_NOFOLLOW` (существующий
  файл/симлинк → отказ); публикация использует два
  `renameat2(RENAME_NOREPLACE)` — сначала staging → root-owned
  `.debian-root-verify-<rand>.img`, затем verify → `debian-root.img`.
  `RENAME_NOREPLACE` — авторитетная защита, `test ! -e` только быстрый отказ;
  **на `mv -n` ничего не полагается** (preflight требует `RENAMEAT2=YES`).
- **Симлинки**: `O_NOFOLLOW` на обоих открытиях; `renameat2` перемещает саму
  запись и не следует по ссылкам; каталог staging и родитель финала проверяются
  на «не симлинк» и `realpath`; финальный путь, являющийся симлинком,
  отклоняется до каких-либо перемещений.
- **Подмена пути между проверкой SHA и публикацией невозможна**: staging-inode
  открывается `O_NOFOLLOW` и замораживается (`fchown(0,0)`, `fchmod(0600)`,
  `fsync`) **через fd до перемещения**; затем `renameat2` в root-owned каталог;
  затем verify-файл открывается `O_NOFOLLOW`, и publisher требует
  **совпадения `(device, inode)`** с замороженным fd; только после этого
  хэшируется **весь файл через fd**. Любая подмена → `PUBLISH-FAIL`.
- **root:root 0600 до появления финального имени**: `fchown/fchmod` выполнены
  до первого `renameat2`; финальное имя создаётся уже с корректными правами и
  владельцем, после публикации это проверяется (`uid/gid/mode/size/inode`).
- **staging-владелец не может подменить файл в ходе проверки/публикации**: после
  перемещения в root-owned каталог он не может ни переименовать, ни удалить
  запись; содержимое заморожено сменой владельца через fd; жёсткие ссылки
  (`st_nlink != 1`) и чужой владелец staging-каталога отклоняются.

## 3. Результаты тестов прерывания и no-clobber

Одноразовая ext4 (те же feature-флаги, что у телефона), privileged-контейнер
(arm64, python3), реальный код receiver/publisher, извлечённый из инструмента:
**42/42 PASS, 0 FAIL** (`review-publish-tests.txt`). Покрытие:

| Тест | Результат |
|---|---|
| T1 happy path: unprivileged receive → root publish | финал SHA = `742e9adb…`-класса источника, `root:root 0600`, размер точный, аллокация разреженная (6.29 MB на 64 MiB номинала), staging-имя удалено |
| T2 существующий финал | publish rc=27, содержимое существующего файла не изменено, staging цел |
| T3 конкурентное создание финала во время publish | publisher rc=36 (EEXIST), файл конкурента цел, перезаписи нет |
| T4 malformed/traversal пути | rc=22/21/21, финал не создан, альтернативный путь не создан |
| T5 symlink-атаки (staging-файл, staging-каталог, финал) | receiver rc=1, publisher rc=29/отказ, цели симлинков не изменены |
| T6 несовпадение SHA после передачи | publisher rc=35, финала нет, staged-байты сохранены для разбора |
| T7 power-loss-эквивалент: kill до финального rename | финала нет (частичный не опубликован), остаётся root-owned verify-файл |
| T7c kill после появления финала | финал полный и валидный, `root:root 0600`, частичного не бывает |
| T8 оборванный SSH-поток | receiver rc=1, только staging-partial, финала нет |
| T9 ENOSPC/короткая запись | rc=1, partial, финала нет, после удаления место восстановлено |
| T10 host-refusals | мало места / финал существует / `RENAMEAT2=NO` / staging-symlink / нет `O_NOFOLLOW` → отказ |
| T11 финальный путь — симлинк | rc=27, цель симлинка не изменена |
| T12 финальная зачистка | никаких остаточных артефактов публикации |

Дополнительно: `--simulate-local` на реальном 8 GiB образе — PASS
(device-side SHA-256 `742e9adb…`, передано 569 376 768 B, публикация
проверена); read-only dry-run против телефона — rc=0; на телефоне
`RENAMEAT2=YES`, `os.pread`/`O_NOFOLLOW` доступны (Python 3.14.10).

## 4. Исправленные owner-only команды

Каждый изменяющий шаг — **отдельная команда владельца**; общей
«передача+публикация» команды нет. Все `sudo`-шаги идут через `ssh -t`
(настоящий TTY для пароля), `BatchMode` для sudo не используется. Удаление —
только точных файлов + `rmdir` пустых каталогов, без рекурсивного `rm -rf`.

```powershell
# 0. Только чтение: предусловия
python tools\debian-migration\gate1\sparse_transfer.py        # dry-run; ожидается DRY-RUN ONLY, 543 чанка, RENAMEAT2=YES
ssh -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.usb pmos@172.16.42.1 `
  "cat /proc/cmdline | tr ' ' '\n' | grep -E 'slot_suffix|serialno'; df -B1 /; ls -la /var/lib/debian 2>&1; cat /sys/class/power_supply/qcom-battery/capacity"

# 1. ЗАПИСЬ (sudo, TTY). Создать /var/lib/debian 0755 и staging 0750 pmos:pmos
python tools\debian-migration\gate1\sparse_transfer.py --setup

# 2. ЗАПИСЬ (без sudo). Sparse-передача + полный SHA-256 на устройстве; печатает <temp>
python tools\debian-migration\gate1\sparse_transfer.py --execute

# 3. ЗАПИСЬ (sudo, TTY). Двухфазный renameat2(RENAME_NOREPLACE) + fd-freeze + полный SHA
python tools\debian-migration\gate1\sparse_transfer.py --publish-only <temp>

# 4. Только чтение + root-хэш через TTY
python tools\debian-migration\gate1\sparse_transfer.py --verify
ssh -t -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.usb pmos@172.16.42.1 `
  "sudo sha256sum /var/lib/debian/debian-root.img; sudo stat -c '%s %b %a %U %G' /var/lib/debian/debian-root.img; df -B1 /"

# Очистка/откат (точные имена; rmdir — проверка пустоты):
# sudo rm -f /var/lib/debian/staging/debian-root-<sha8>-<UTC>.img.partial
# sudo rm -f /var/lib/debian/debian-root.img
# sudo rmdir /var/lib/debian/staging
# sudo rmdir /var/lib/debian
```

## 5. Подтверждение неизменности артефактов (SHA-256)

Пересчитано после всех правок; совпадает с замороженным набором Gate 0:

| Артефакт | SHA-256 |
|---|---|
| `build/debian-rootfs/debian-root1.img` | `742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560` |
| `build/debian-rootfs/boot-debian-test.img` | `9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a` |
| `tools/debian-migration/storage/initramfs/init.debian` | `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` |
| `build/debian-rootfs/rootfs.tar` | `6ba1fa757e1cac7a87b962273531171b17db482027beb903711f3c760f6941f0` |

Boot-образ **не пересобирался**; аудит его cmdline: `panic=30` есть, `init=`
нет. `boot_a` и slot B не затрагивались (устройство только читалось).

## 6. Вердикт

**GATE 1: READY** — все замечания ревью закрыты (PID 1 recovery исправлен,
публикация переведена на верифицируемый no-replace примитив, symlink/гонки/
прерывания проверены, owner-команды исправлены), замороженные артефакты
не изменены. **Gate 1 по-прежнему НЕ авторизован:** передача не выполнялась;
первая изменяющая команда (`--setup`) должна быть запущена владельцем лично
после отдельного одобрения и свежей проверки батареи ≥60 %. Gate 2
(`fastboot boot`) — отдельная авторизация; flash запрещён.
