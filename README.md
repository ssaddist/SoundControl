<p align="center">
  <img src="docs/icon.png" width="128" alt="Sound Control icon">
</p>

<h1 align="center">Sound Control</h1>

<p align="center">
  A per-app volume mixer for the macOS menu bar, with a separate microphone for every app.<br>
  Native Swift. No third-party dependencies.
</p>

<p align="center">
  <a href="#english"><b>English</b></a>
  &nbsp;·&nbsp;
  <a href="#russian"><b>Русский</b></a>
</p>

<p align="center">
  <img src="docs/screenshot.png" width="360" alt="Sound Control panel: output and microphone sliders, per-app volume, Zoom set to the silent mic">
</p>

---

<a id="english"></a>

## English

### What it does

- **Volume for each app.** Turn Spotify down and leave your call as loud as it was. One click mutes an app.
- **Boost up to 200%** for quiet sources. Off by default.
- **Devices in one place:** output, system sounds, microphone and their levels.
- **A microphone for each app.** Zoom can use your headset while another app uses the built-in mic.
- **Silent mic.** Give an app a microphone that only ever sends silence, so nothing slips into an important meeting.
- **Warnings** when changing a call app's volume may cause echo, or when an app bypasses the virtual mic.
- **Appearance:** panel transparency and Liquid Glass strength.
- Opens at login and shows in the Dock if you want it to. English and Russian interface.

### Download

Get the latest `SoundControl-x.y.z.dmg` from the [Releases page](https://github.com/ssaddist/SoundControl/releases/latest), open it and drag Sound Control to Applications.

### Requirements

- macOS 14.4 Sonoma or later. Liquid Glass needs macOS 26.
- Apple Silicon or Intel: the build is universal.
- Xcode 26 or later to build from source.

### Building from source

```bash
git clone https://github.com/ssaddist/SoundControl.git
cd SoundControl
./build.sh --install
```

`./build.sh` builds the app into `build/`, `./build.sh --dmg` also packs a disk image, and `./build.sh --install` copies the app to Applications and launches it.

### Updates

Sound Control checks GitHub Releases once a day. When a new version is out, an **Update** button appears in the panel and in Settings. One click downloads the disk image, verifies its checksum and signature, replaces the app and reopens it. You can also check by hand in **Settings → Updates**.

The virtual microphone driver is not updated automatically. If a release notes say the driver changed, remove it and install it again in Settings.

### First launch

The app isn't signed with an Apple developer certificate. If you download a build, macOS blocks the first launch: open **System Settings → Privacy & Security** and choose **Open Anyway**.

macOS asks for two permissions:

- **System audio recording**, to change the volume of other apps. Without it an app you turn down may go silent.
- **Microphone**, only for the virtual microphone.

### Virtual microphone (experimental)

A separate mic per app needs an audio driver. Install it from **Settings → Virtual microphone**. macOS asks for your password, and sound drops out for about a second.

After that, **Sound Control Mic** becomes the default input. Apps that have their own device list (Zoom, Discord, OBS) need it selected there once.

The driver has been tested in isolation, but not yet broadly on real calls. Check that the silent mic works for your app before you rely on it.

- The silent mic only affects apps that read Sound Control Mic. An app that picks a physical mic directly bypasses it, and the panel shows a warning.
- While Sound Control isn't running, the virtual mic sends silence.
- Up to four different physical microphones can be in use at once.

### Uninstall

1. **Settings → Virtual microphone → Remove**, if you installed the driver.
2. Turn off **Open at login**, quit the app and delete it from Applications.

If sound misbehaves and the app won't open, remove the driver by hand:

```bash
sudo rm -rf /Library/Audio/Plug-Ins/HAL/SoundControl.driver && sudo killall coreaudiod
```

### How it works

| Part | What it uses |
|---|---|
| App volume | Core Audio process taps: the app's sound is captured, muted at the source and played back at your level. Apps at 100% are left untouched. |
| Virtual microphone | An AudioServerPlugIn in user space, no kernel extension. It gives each client its own source or silence. |
| Interface | SwiftUI `MenuBarExtra` |

Audio stays on your Mac: the app has no networking code and records nothing to disk.

### Known limitations

- Safari plays sound through a WebKit system process, so its volume and mic may not be detected.
- A very long app list doesn't scroll yet.
- macOS may ask for permissions again after you rebuild the app.

---

<a id="russian"></a>

## Русский

### Что умеет

- **Своя громкость у каждого приложения.** Сделайте Spotify тише, а звонок оставьте как был. Звук приложения выключается в один клик.
- **Усиление до 200%** для тихих источников. По умолчанию выключено.
- **Все устройства в одном месте:** выход, системные звуки, микрофон и их уровни.
- **Свой микрофон для каждого приложения.** Zoom может слушать гарнитуру, а другая программа — встроенный микрофон.
- **Микрофон-заглушка.** Приложение получает только тишину, и на важном созвоне не вырвется ничего лишнего.
- **Предупреждения**, если громкость приложения для звонков может вызвать эхо или программа слушает микрофон в обход виртуального.
- **Внешний вид:** прозрачность панели и сила эффекта Liquid Glass.
- Автозапуск и значок в Dock по желанию. Интерфейс на русском и английском.

### Скачать

Возьмите свежий `SoundControl-x.y.z.dmg` на [странице релизов](https://github.com/ssaddist/SoundControl/releases/latest), откройте образ и перетащите Sound Control в «Программы».

### Требования

- macOS 14.4 Sonoma или новее. Для Liquid Glass нужна macOS 26.
- Apple Silicon или Intel: сборка универсальная.
- Для сборки из исходников нужен Xcode 26 или новее.

### Сборка из исходников

```bash
git clone https://github.com/ssaddist/SoundControl.git
cd SoundControl
./build.sh --install
```

`./build.sh` собирает приложение в `build/`, `./build.sh --dmg` дополнительно упаковывает образ, а `./build.sh --install` копирует приложение в «Программы» и запускает его.

### Обновления

Sound Control раз в сутки смотрит релизы на GitHub. Когда выходит новая версия, в панели и в настройках появляется кнопка **«Обновить»**. Один клик: приложение скачает образ, проверит контрольную сумму и подпись, заменит себя и откроется заново. Проверить вручную можно в **«Настройки» → «Обновления»**.

Драйвер виртуального микрофона автоматически не обновляется. Если в описании релиза сказано, что драйвер изменился, удалите его в настройках и установите снова.

### Первый запуск

Приложение не подписано сертификатом разработчика Apple. Если вы скачали готовую сборку, macOS заблокирует первый запуск: откройте **«Системные настройки» → «Конфиденциальность и безопасность»** и нажмите **«Всё равно открыть»**.

macOS попросит два разрешения:

- **Запись системного звука** — чтобы менять громкость других программ. Без него приглушённое приложение может замолчать совсем.
- **Микрофон** — только для виртуального микрофона.

### Виртуальный микрофон (экспериментально)

Чтобы у каждого приложения был свой микрофон, нужен аудиодрайвер. Он устанавливается в разделе **«Настройки» → «Виртуальный микрофон»**. macOS спросит пароль, а звук пропадёт примерно на секунду.

После этого **Sound Control Mic** станет микрофоном по умолчанию. В программах со своим списком устройств (Zoom, Discord, OBS) его нужно один раз выбрать вручную.

Драйвер проверен отдельно от системы, но на настоящих звонках его ещё мало тестировали. Прежде чем полагаться на заглушку, убедитесь, что она работает с вашей программой.

- Заглушка действует только на приложения, которые читают Sound Control Mic. Если программа выбрала физический микрофон напрямую, в панели появится предупреждение.
- Пока Sound Control не запущен, виртуальный микрофон передаёт тишину.
- Одновременно можно использовать не больше четырёх разных физических микрофонов.

### Удаление

1. Если ставили драйвер: **«Настройки» → «Виртуальный микрофон» → «Удалить»**.
2. Отключите автозапуск, закройте приложение и удалите его из «Программ».

Если звук ведёт себя странно, а приложение не открывается, удалите драйвер вручную:

```bash
sudo rm -rf /Library/Audio/Plug-Ins/HAL/SoundControl.driver && sudo killall coreaudiod
```

### Как устроено

| Часть | Технология |
|---|---|
| Громкость приложений | Process taps из Core Audio: звук программы перехватывается, оригинал глушится, а копия играет с вашим уровнем. Приложения на 100% не затрагиваются. |
| Виртуальный микрофон | AudioServerPlugIn в пространстве пользователя, без расширений ядра. Каждому клиенту отдаёт свой источник или тишину. |
| Интерфейс | SwiftUI `MenuBarExtra` |

Звук не покидает ваш Mac: в приложении нет сетевого кода и записи на диск.

### Ограничения

- Safari выводит звук через системный процесс WebKit, поэтому его громкость и микрофон могут не определяться.
- Очень длинный список приложений пока не прокручивается.
- После пересборки macOS может заново спросить разрешения.

---

## License

[MIT](LICENSE)
