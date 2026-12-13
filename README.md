# SwimEntry for macOS

[English](#english) · [Русский](#русский) · [Download / Скачать](https://github.com/Alhimes/SwimEntry/releases/latest)

## English

SwimEntry is an offline editor for preparing swimming meet entries on a Mac. It opens LENEX 2.0 and 3.0 invitations, lets you enter a team, swimmers, individual events and relays, and exports an entry file for the meet organizer. The application interface is in Russian. Swimmer data and drafts stay on the Mac.

### Download and use

1. Download `SwimEntry-macOS-universal.zip` from the [latest release](https://github.com/Alhimes/SwimEntry/releases/latest).
2. Unzip the archive and move `SwimEntry.app` to **Applications**.
3. Choose **Открыть файл** to open an invitation from the organizer, or **Учебный пример** to try the built-in sample.
4. Type entry times as digits. For example, `010532` becomes `01:05:32` (minutes, seconds, hundredths). Leave the field blank for an entry without a time.
5. Export LXF or LEF for the organizer, or use PDF, CSV or printing for your records.

The universal archive contains Apple Silicon and Intel builds. It targets macOS 11 or later on Apple Silicon and macOS 10.15 or later on Intel. The app was tested on Apple Silicon with macOS 26.7.3. The downloadable preview uses ad-hoc signing and has no Apple notarization. Gatekeeper may block the downloaded build.

### Build and test

On a Mac with Xcode Command Line Tools, run:

```sh
./scripts/build.sh release
./scripts/test.sh
```

The build produces `dist/SwimEntry-macOS-universal.zip`. You can pass an optional LENEX invitation path to `scripts/test.sh` to check a real file. Set `SWIMENTRY_PREPARE_UI=1` when the test app needs to be launched through Finder. The script prints the test app and results paths.

## Русский

SwimEntry — офлайн-редактор заявок на соревнования по плаванию для Mac. Он открывает приглашения LENEX 2.0 и 3.0, позволяет добавить команду, спортсменов, индивидуальные старты и эстафеты и выгрузить заявку для организатора. Интерфейс на русском языке. Данные спортсменов и черновики хранятся на Mac.

### Как скачать и пользоваться

1. Скачайте `SwimEntry-macOS-universal.zip` из [последнего релиза](https://github.com/Alhimes/SwimEntry/releases/latest).
2. Распакуйте архив и перенесите `SwimEntry.app` в папку **Программы**.
3. Нажмите **Открыть файл**, чтобы загрузить приглашение организатора, или **Учебный пример**, чтобы попробовать приложение.
4. Вводите заявочное время цифрами. Например, `010532` отображается как `01:05:32` (минуты, секунды, сотые). Для заявки без времени оставьте поле пустым.
5. Сохраните LXF или LEF для организатора. Для просмотра и печати доступны PDF и CSV.

В универсальном архиве есть сборки для Apple Silicon и Intel. Целевые версии — macOS 11 и новее для Apple Silicon, macOS 10.15 и новее для Intel. Приложение проверено на Apple Silicon с macOS 26.7.3. Предварительная сборка подписана ad hoc и не прошла нотариализацию Apple. Gatekeeper может заблокировать загруженное приложение.

### Сборка и тестирование

На Mac с Xcode Command Line Tools выполните:

```sh
./scripts/build.sh release
./scripts/test.sh
```

Сборка создаёт `dist/SwimEntry-macOS-universal.zip`. В `scripts/test.sh` можно передать путь к приглашению LENEX, чтобы проверить реальный файл. Если тестовое приложение нужно открыть через Finder, задайте `SWIMENTRY_PREPARE_UI=1`. Скрипт выведет пути к тестовому приложению и результатам.
