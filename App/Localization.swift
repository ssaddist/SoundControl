import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case en, ru

    var id: String { rawValue }

    static var system: AppLanguage {
        Locale.preferredLanguages.first?.hasPrefix("ru") == true ? .ru : .en
    }

    var nativeName: String {
        switch self {
        case .en: return "English"
        case .ru: return "Русский"
        }
    }

    var strings: Strings {
        switch self {
        case .en: return .en
        case .ru: return .ru
        }
    }
}

struct Strings {
    let subtitle: String
    let mixer: String
    let output: String
    let systemSounds: String
    let microphone: String
    let apps: String
    let noApps: String
    let defaultMic: String
    let muteMic: String
    let mute: String
    let unmute: String
    let recording: String
    let echoWarning: String
    let directMicWarning: String
    let driverHint: String
    let settings: String
    let quit: String
    let quitTitle: String
    let quitMessage: String
    let cancel: String
    let general: String
    let boost: String
    let boostHint: String
    let launchAtLogin: String
    let showInDock: String
    let language: String
    let appearance: String
    let transparency: String
    let virtualMic: String
    let installed: String
    let notInstalled: String
    let install: String
    let uninstall: String
    let working: String
    let installHint: String
    let driverMissingFiles: String
    let actionFailed: String
    let version: String
    let updates: String
    let check: String
    let checking: String
    let upToDate: String
    let checkFailed: String
    let installFailed: String
    let updating: String
    let updatePrefix: String
    let availablePrefix: String

    func updateTo(_ v: String) -> String { "\(updatePrefix) \(v)" }
    func updateAvailable(_ v: String) -> String { "\(availablePrefix) \(v)" }

    static let en = Strings(
        subtitle: "Volume mixer",
        mixer: "Mixer",
        output: "Output",
        systemSounds: "System sounds",
        microphone: "Microphone",
        apps: "Apps",
        noApps: "No apps are using audio right now",
        defaultMic: "Default",
        muteMic: "Silent mic",
        mute: "Mute",
        unmute: "Unmute",
        recording: "Using the microphone",
        echoWarning: "Changing the volume of a call app can cause echo for the people you talk to.",
        directMicWarning: "This app is reading a physical mic directly. Select Sound Control Mic in its audio settings.",
        driverHint: "Install the virtual microphone in Settings to choose a mic for each app.",
        settings: "Settings",
        quit: "Quit",
        quitTitle: "Quit Sound Control?",
        quitMessage: "Apps with the silent mic stay muted. Every app that uses Sound Control Mic will hear silence until you open Sound Control again.",
        cancel: "Cancel",
        general: "General",
        boost: "Boost up to 200%",
        boostHint: "Lets app sliders go past 100%. Loud sources may distort.",
        launchAtLogin: "Open at login",
        showInDock: "Show in Dock",
        language: "Language",
        appearance: "Appearance",
        transparency: "Panel transparency",
        virtualMic: "Virtual microphone",
        installed: "Installed",
        notInstalled: "Not installed",
        install: "Install",
        uninstall: "Remove",
        working: "Working…",
        installHint: "Adds Sound Control Mic, which lets each app use its own microphone or a silent one. macOS will ask for your password, and sound will drop out for about a second.",
        driverMissingFiles: "The driver is missing from the app bundle",
        actionFailed: "Couldn't complete the action",
        version: "Version",
        updates: "Updates",
        check: "Check",
        checking: "Checking…",
        upToDate: "You have the latest version",
        checkFailed: "Couldn’t check for updates",
        installFailed: "Update failed. Download it from GitHub",
        updating: "Updating…",
        updatePrefix: "Update to",
        availablePrefix: "Available:"
    )

    static let ru = Strings(
        subtitle: "Микшер громкости",
        mixer: "Микшер",
        output: "Выход",
        systemSounds: "Системные звуки",
        microphone: "Микрофон",
        apps: "Приложения",
        noApps: "Сейчас ни одно приложение не использует звук",
        defaultMic: "По умолчанию",
        muteMic: "Заглушка",
        mute: "Выключить звук",
        unmute: "Включить звук",
        recording: "Использует микрофон",
        echoWarning: "Если менять громкость приложения для звонков, собеседники могут слышать эхо.",
        directMicWarning: "Приложение слушает физический микрофон напрямую. Выберите Sound Control Mic в его настройках звука.",
        driverHint: "Чтобы выбирать микрофон для каждого приложения, установите виртуальный микрофон в настройках.",
        settings: "Настройки",
        quit: "Выйти",
        quitTitle: "Выйти из Sound Control?",
        quitMessage: "Заглушки продолжат работать: все приложения, которые используют Sound Control Mic, будут получать тишину, пока вы снова не откроете Sound Control.",
        cancel: "Отмена",
        general: "Основные",
        boost: "Усиление до 200%",
        boostHint: "Позволяет поднимать громкость приложений выше 100%. Громкий звук может искажаться.",
        launchAtLogin: "Открывать при входе в систему",
        showInDock: "Показывать в Dock",
        language: "Язык",
        appearance: "Внешний вид",
        transparency: "Прозрачность панели",
        virtualMic: "Виртуальный микрофон",
        installed: "Установлен",
        notInstalled: "Не установлен",
        install: "Установить",
        uninstall: "Удалить",
        working: "Подождите…",
        installHint: "Добавляет Sound Control Mic: с ним каждое приложение получает свой микрофон или заглушку. macOS попросит пароль, а звук пропадёт примерно на секунду.",
        driverMissingFiles: "В пакете приложения нет драйвера",
        actionFailed: "Не удалось выполнить действие",
        version: "Версия",
        updates: "Обновления",
        check: "Проверить",
        checking: "Проверяем…",
        upToDate: "У вас последняя версия",
        checkFailed: "Не удалось проверить обновления",
        installFailed: "Не удалось обновить. Скачайте с GitHub",
        updating: "Обновление…",
        updatePrefix: "Обновить до",
        availablePrefix: "Доступна версия"
    )
}
