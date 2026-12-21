import Foundation
import Security

enum EngineChoice: String {
    case auto, apple, groq, gemini, openai, claude

    var name: String {
        switch self {
        case .auto: "Tự động"
        case .apple: "Apple on-device"
        case .groq: "Groq"
        case .gemini: "Gemini"
        case .openai: "ChatGPT"
        case .claude: "Claude"
        }
    }

    /// nil for engines that need no API key.
    var account: Keychain.Account? {
        switch self {
        case .auto, .apple: nil
        case .groq: .groq
        case .gemini: .gemini
        case .openai: .openai
        case .claude: .claude
        }
    }
}

enum Settings {
    static let engineKey = "engine", modelKey = "model", geminiModelKey = "geminiModel", enabledKey = "enabled", blockedKey = "blockedApps"
    static let defaultModel = "claude-opus-5-5"
    static let defaultGeminiModel = "gemini-3.5-flash-lite"

    /// Terminals, code editors and password managers: a bubble there is noise or a risk.
    static let defaultBlocked = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "com.apple.dt.Xcode", "com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords",
    ]

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            engineKey: EngineChoice.auto.rawValue, modelKey: defaultModel, geminiModelKey: defaultGeminiModel,
            enabledKey: true, blockedKey: defaultBlocked,
        ])
    }

    static var engine: EngineChoice {
        EngineChoice(rawValue: UserDefaults.standard.string(forKey: engineKey) ?? "") ?? .auto
    }
    static var model: String { UserDefaults.standard.string(forKey: modelKey) ?? defaultModel }
    static var geminiModel: String { UserDefaults.standard.string(forKey: geminiModelKey) ?? defaultGeminiModel }
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
    static var blocked: [String] {
        get { UserDefaults.standard.stringArray(forKey: blockedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: blockedKey) }
    }
}

enum Keychain {
    enum Account: String { case claude = "anthropic-api-key", gemini = "gemini-api-key", openai = "openai-api-key", groq = "groq-api-key" }

    private static func query(_ account: Account) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "EngFix", kSecAttrAccount as String: account.rawValue]
    }

    static func load(_ account: Account) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty string removes the key.
    static func save(_ key: String, _ account: Account) -> Bool {
        let query = query(account)
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let value = [kSecValueData as String: Data(key.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(value) { $1 } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
