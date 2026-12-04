# lineage-pve-vm

Резервная Android-среда на Proxmox. Это виртуальная машина с **LineageOS 23.2 (Android 16 QPR2)**, в которой есть **KernelSU** (встроен в ядро) и **Google Play** (MindTheGapps). Она восстанавливается из бэкапов рутованного телефона. Если с телефоном что-то случится, ты не останешься без своих приложений и данных.

Сборка идёт из официального таргета LineageOS `virtio_x86_64` через GitHub Actions на **self-hosted раннере**, который работает в отдельной ВМ на твоём Proxmox.

| Компонент | Значение по умолчанию |
|---|---|
| LineageOS | `lineage-23.2`, `virtio_x86_64`, `userdebug`, Virtual A/B |
| Ядро | `kernel/virt/virtio` (6.12), собирается из исходников вместе с системой |
| Root | KernelSU `v3.3.1`, built-in, `CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y` |
| GApps | MindTheGapps, ветка `baklava` (x86_64), вшиты в образ |
| Результат | установочный ISO и OTA-zip |

Все настройки собраны в [`config.env`](config.env). Основные из них можно менять прямо в форме запуска workflow.

---

## 1. ВМ для сборки (один раз)

Создай на Proxmox ВМ с **Ubuntu Server 24.04**:

- CPU: 16+ vCPU (`cpu: host`). Чем больше ядер, тем быстрее сборка.
- RAM: 32 ГБ и больше. Скрипт добавит zram swap.
- Диск: **400 ГБ и больше** (исходники ~200 ГБ + `out/` ~100 ГБ + ccache 80 ГБ). Лучше на SSD.

Внутри ВМ выполни:

```bash
sudo apt install -y git
git clone https://github.com/DrLingvo/lineage-pve-vm
cd lineage-pve-vm
```

Возьми токен раннера на странице GitHub: **Settings → Actions → Runners → New self-hosted runner** (это строка после `--token`). Затем:

```bash
sudo ./scripts/runner-setup.sh <TOKEN>
```

Скрипт поставит зависимости сборки, `repo` и zram, создаст пользователя `builder`, зарегистрирует раннер с меткой `lineage` и запустит его как службу. В конце он выведет публичный SSH-ключ `builder`: он нужен для шага 2.3.

После этого раннер должен появиться в **Settings → Actions → Runners** со статусом *Idle*.

## 2. Сборка

1. Открой **Actions → Build LineageOS → Run workflow**. Параметры по умолчанию соответствуют плану, нажми **Run**.
2. Первая сборка займёт 4–10 часов в зависимости от CPU и диска: синхронизация примерно 200 ГБ плюс полная компиляция. Повторные сборки с ccache идут заметно быстрее.
3. Результат лежит на ВМ сборки в `/srv/android/artifacts/latest/`:
   - `lineage-23.2-<дата>-UNOFFICIAL-virtio_x86_64.iso` — установщик;
   - `lineage-...zip` — OTA для обновлений;
   - `build-info.txt`, `SHA256SUMS`, `manifest-pinned.xml`.

   Краткая сводка видна в Summary запуска.

   **Автокопирование ISO в Proxmox (по желанию).** Добавь публичный ключ `builder` в `/root/.ssh/authorized_keys` на хосте Proxmox. Затем в репозитории открой **Settings → Secrets and variables → Actions → Variables** и создай переменную `PVE_ISO_TARGET` со значением `root@<pve-host>:/var/lib/vz/template/iso`. Без этого ISO придётся скопировать вручную (`scp`) или загрузить через интерфейс Proxmox (*local → ISO Images → Upload*).

Раз в квартал workflow запускается сам (cron) и делает свежую сборку.

## 3. Создание ВМ на Proxmox

На **хосте** Proxmox (под root):

```bash
apt install -y libgl1 libegl1          # нужно для VirGL (3D)
git clone https://github.com/DrLingvo/lineage-pve-vm
cd lineage-pve-vm/proxmox
./create-vm.sh                          # возьмёт самый свежий lineage ISO из 'local'
```

Параметры задаются в блоке CONFIG в начале скрипта или через переменные окружения. Например:

```bash
VMID=9100 CORES=4 MEMORY_MB=8192 DATA_DISK_GB=128 DISK_STORAGE=local-lvm ./create-vm.sh
```

Что создаёт скрипт: q35 + OVMF (без Secure Boot), `vda` 16 ГБ под систему, `vdb` 128 ГБ под данные (оба VirtIO Block), ISO на SATA, видео `virtio-gl` (VirGL), tablet, сеть virtio.

> Вариант с GVT-g/passthrough Intel тоже поддерживается: в образ входят Mesa iris/crocus и i915. Но VirGL проще и не занимает iGPU, поэтому он используется по умолчанию.

## 4. Установка LineageOS в ВМ

1. Запусти ВМ и открой консоль (noVNC или SPICE).
2. В меню загрузки выбери первый пункт, **Install LineageOS**.
3. В recovery:
   - **Factory reset → Format data/factory reset → Format data**;
   - **Apply update → Choose INSTALL → `lineage-…zip`**;
   - **Reboot system now**.
4. Отключи ISO на хосте:
   ```bash
   qm set 9100 --delete sata0 --boot order=virtio0
   ```
5. При загрузке выбирай первый пункт меню (Mesa, 3D). Если экран чёрный, зайди в **Advanced options → … (Swiftshader graphics)** и проверь, стоят ли на хосте `libgl1 libegl1`.
6. **Сразу сделай снапшот** «clean-install». К нему можно откатиться в любой момент.

## 5. Первая настройка

1. Пройди мастер настройки и войди в аккаунт Google.
2. Поставь **менеджер KernelSU** той же версии, что в ядре (`v3.3.1`). APK лежит на странице релизов: <https://github.com/tiann/KernelSU/releases>. Менеджер должен показать «Working / Built-in».
3. Поставь свой инструмент бэкапов (Swift Backup или Neo Backup) и выдай ему root.
4. Поставь Syncthing.

## 6. Зеркало телефона

**На телефоне:**

- Swift Backup (или Neo Backup) по расписанию каждую ночь сохраняет **приложения + данные + external data** в отдельную папку.
- Syncthing синхронизирует эту папку с хостом или NAS: всегда в сторону ВМ и только на отправку (*Send Only*).
- Отдельно включи экспорт 2FA (Aegis), контактов и календаря (Google или CardDAV/CalDAV).

**В ВМ (когда телефон умер, или для пробного восстановления):**

1. Syncthing принимает папку с бэкапами (*Receive Only*).
2. **Сначала поставь приложения из Play Store**, чтобы получить их x86_64-версии. APK из бэкапа телефона собраны под arm64 и сюда не подойдут.
3. В Swift Backup или Neo Backup восстанови **только данные** (*Data only*) поверх установленных приложений.
4. Приложения, которые шифруют данные ключом из keystore или привязаны к устройству (банки, часть мессенджеров, Wallet), попросят войти заново. Это ожидаемо.

> ⚠️ Не держи телефон и ВМ активными с одними и теми же сессиями одновременно. Две живые копии одного аккаунта могут включить антифрод. Режим работы «холодный резерв»: бэкапы приходят постоянно, а восстанавливаешь, когда нужно. Пробное восстановление делай на клоне ВМ (`qm clone`), а потом удаляй клон.

## 7. Play Integrity (по желанию)

Через менеджер KernelSU ставятся модули ZygiskNext → Play Integrity Fork → (TrickyStore). Чего ожидать на x86 без аппаратного TEE: **BASIC** проходит, **DEVICE** — только с подменой fingerprint и keybox (такие ключи регулярно отзывают), **STRONG** недостижим.

## 8. Обновление

1. Запусти workflow заново или дождись квартальной сборки.
2. **Сделай снапшот ВМ.**
3. Подключи новый ISO и загрузись с него:
   ```bash
   qm set 9100 --sata0 local:iso/<новый>.iso,media=cdrom --boot "order=sata0;virtio0"
   ```
   В меню выбери **Install LineageOS**, затем **Apply update → Choose INSTALL → `lineage-…zip`**. **Format data не делай**, иначе данные сотрутся. Потом **Reboot** и снова отключи ISO (как в шаге 4.4).
   OTA для сборок `virtio_*` LineageOS не выпускает, поэтому обновление ставится только вручную.
4. Если что-то пошло не так, откатись на снапшот.

Бэкап самой ВМ: задание Proxmox Backup Server или `vzdump` по расписанию.

## Решение проблем

| Симптом | Что сделать |
|---|---|
| `GApps branch 'baklava' not found` | Скрипт выведет список веток. Запусти workflow с правильной веткой Android 16 в поле *gapps_branch*. |
| `x86_64-vendor.mk not found` | В этой ветке MindTheGapps нет x86_64. Собери с *with_gapps = false* и поставь GApps отдельно. |
| Kernel panic при загрузке (KernelSU на x86_64) | Собери с другим `KSU_REF` или временно отключи `KSU_ENABLE=false` в `config.env`, чтобы проверить, что дело в нём. |
| Не загружается совсем | В настройках CPU ВМ нужен SSE4.2 (`cpu: host` это даёт). Диски должны быть VirtIO Block, а не SCSI. |
| Видео не воспроизводится, неправильные цвета | Известные проблемы `virtio_*` с Swiftshader. С VirGL (Mesa) должно быть нормально. |
| Сборка падает по памяти | Уменьши `BUILD_JOBS` в `config.env` или добавь RAM. |

## Структура

```
config.env                  все настройки
scripts/runner-setup.sh     подготовка ВМ сборки + регистрация раннера
scripts/build.sh            sync | patch | build | collect
proxmox/create-vm.sh        создание ВМ на хосте Proxmox
.github/workflows/build.yml сборка на self-hosted раннере
.github/workflows/lint.yml  shellcheck
```
