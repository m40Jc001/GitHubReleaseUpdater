import Foundation

/// Every text the update UI shows. Use `.english`, `.simplifiedChinese`, `.brazilianPortuguese`, `.automatic`, or copy one and change the fields you need.
public struct UpdaterStrings: Sendable {
    public var checkForUpdates: String
    public var checking: String
    public var downloading: @Sendable (_ percent: Int) -> String
    public var installing: String
    public var updateTo: @Sendable (_ version: String) -> String
    public var versionLine: @Sendable (_ version: String) -> String
    public var automaticallyCheck: String

    public var updateAvailableTitle: @Sendable (_ appName: String, _ version: String) -> String
    public var updateAvailableMessage: @Sendable (_ current: String, _ size: String) -> String
    public var updateButton: String
    public var laterButton: String
    public var dontRemindButton: String

    public var upToDateTitle: String
    public var upToDateMessage: @Sendable (_ current: String) -> String
    public var checkFailedTitle: String
    public var updateFailedTitle: String
    public var updateFailedFooter: String
    public var okButton: String
    public var restartNeededTitle: String
    public var restartNeededMessage: @Sendable (_ version: String) -> String

    public var availableNotificationBody: @Sendable (_ version: String) -> String
    public var updatedNotificationTitle: @Sendable (_ appName: String, _ version: String) -> String
    public var updatedNotificationBody: String

    public static let english = UpdaterStrings(
        checkForUpdates: "Check for Updates…",
        checking: "Checking for Updates…",
        downloading: { "Downloading Update… \($0)%" },
        installing: "Installing Update…",
        updateTo: { "Update to \($0)…" },
        versionLine: { "Version \($0)" },
        automaticallyCheck: "Automatically Check for Updates",
        updateAvailableTitle: { "\($0) \($1) is available" },
        updateAvailableMessage: { "You have \($0). The update is \($1) and the app restarts when it is installed." },
        updateButton: "Update",
        laterButton: "Later",
        dontRemindButton: "Don't remind me automatically",
        upToDateTitle: "You're up to date",
        upToDateMessage: { "Version \($0) is the latest." },
        checkFailedTitle: "Couldn't check for updates",
        updateFailedTitle: "Update failed",
        updateFailedFooter: "Nothing was changed; the current version is still installed.",
        okButton: "OK",
        restartNeededTitle: "Restart to Finish Updating",
        restartNeededMessage: { "Version \($0) is installed. Quit and reopen the app to start using it." },
        availableNotificationBody: { "Click to update, or choose “Update to \($0)…” from the menu." },
        updatedNotificationTitle: { "\($0) was updated to \($1)" },
        updatedNotificationBody: "The new version is running."
    )

    public static let simplifiedChinese = UpdaterStrings(
        checkForUpdates: "检查更新…",
        checking: "正在检查更新…",
        downloading: { "正在下载更新… \($0)%" },
        installing: "正在安装更新…",
        updateTo: { "更新到 \($0)…" },
        versionLine: { "版本 \($0)" },
        automaticallyCheck: "自动检查更新",
        updateAvailableTitle: { "\($0) 有新版本 \($1)" },
        updateAvailableMessage: { "现在的版本是 \($0)。更新会下载约 \($1)，装好后会自动重新启动。" },
        updateButton: "更新",
        laterButton: "以后再说",
        dontRemindButton: "不再自动提示",
        upToDateTitle: "已经是最新版本",
        upToDateMessage: { "现在的版本是 \($0)。" },
        checkFailedTitle: "检查更新失败",
        updateFailedTitle: "更新失败",
        updateFailedFooter: "没有改动任何东西，现在的版本还在。",
        okButton: "好",
        restartNeededTitle: "重新打开以完成更新",
        restartNeededMessage: { "\($0) 版已经装好，退出并重新打开 app 就会使用新版本。" },
        availableNotificationBody: { "点这里更新，或者在菜单里选「更新到 \($0)…」。" },
        updatedNotificationTitle: { "\($0) 已更新到 \($1)" },
        updatedNotificationBody: "新版本已经在运行了。"
    )

    public static let brazilianPortuguese = UpdaterStrings(
        checkForUpdates: "Verificar Atualizações…",
        checking: "Verificando Atualizações…",
        downloading: { "Baixando Atualização… \($0)%" },
        installing: "Instalando Atualização…",
        updateTo: { "Atualizar para \($0)…" },
        versionLine: { "Versão \($0)" },
        automaticallyCheck: "Verificar Atualizações Automaticamente",
        updateAvailableTitle: { "\($0) \($1) está disponível" },
        updateAvailableMessage: { "Você tem a versão \($0). A atualização tem \($1) e o app será reiniciado após a instalação." },
        updateButton: "Atualizar",
        laterButton: "Mais Tarde",
        dontRemindButton: "Não me lembrar automaticamente",
        upToDateTitle: "O app está atualizado",
        upToDateMessage: { "A versão \($0) é a mais recente." },
        checkFailedTitle: "Não foi possível verificar atualizações",
        updateFailedTitle: "Falha na atualização",
        updateFailedFooter: "Nada foi alterado; a versão atual continua instalada.",
        okButton: "OK",
        restartNeededTitle: "Reinicie para Concluir a Atualização",
        restartNeededMessage: { "A versão \($0) foi instalada. Encerre e reabra o app para começar a usá-la." },
        availableNotificationBody: { "Clique para atualizar ou escolha “Atualizar para \($0)…” no menu." },
        updatedNotificationTitle: { "\($0) foi atualizado para \($1)" },
        updatedNotificationBody: "A nova versão já está em execução."
    )

    /// `.simplifiedChinese` when the app's preferred localization is Chinese,
    /// `.brazilianPortuguese` when it is Portuguese, otherwise `.english`.
    public static var automatic: UpdaterStrings {
        let language = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return forLanguage(language)
    }

    static func forLanguage(_ language: String) -> UpdaterStrings {
        let normalized = language.lowercased().replacingOccurrences(of: "_", with: "-")
        if normalized == "zh" || normalized.hasPrefix("zh-") {
            return .simplifiedChinese
        }
        if normalized == "pt" || normalized.hasPrefix("pt-") {
            return .brazilianPortuguese
        }
        return .english
    }
}
