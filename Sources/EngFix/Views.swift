import EngFixCore
import ServiceManagement
import SwiftUI

@MainActor
final class PopupModel: ObservableObject {
    enum State { case confirm, loading, done(Suggestion, EngineChoice), failed(String) }
    @Published var state: State = .loading
    @Published var message: String?
    @Published var busy = false
    var original = ""
    var canReplace = true
    var onReplace: (String) -> Void = { _ in }
    var onCopy: (String) -> Void = { _ in }
    var onRetry: () -> Void = {}
    var onSettings: () -> Void = {}
    var onClose: () -> Void = {}
    var onResize: (CGSize) -> Void = { _ in }
}

struct BubbleView: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "wand.and.sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.indigo.gradient))
                .scaleEffect(hover ? 1.12 : 1)
        }
        .buttonStyle(.plain)
        .frame(width: 30, height: 30)
        .onHover { hover = $0 }
        .help("Sửa tiếng Anh")
        .accessibilityLabel("Sửa tiếng Anh")
    }
}

struct PopupView: View {
    static let width: CGFloat = 420
    static let maxHeight: CGFloat = 460
    @ObservedObject var model: PopupModel
    @State private var height: CGFloat = 90

    var body: some View {
        ScrollView {
            content
                .padding(14)
                .frame(width: Self.width, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    height = min(h, Self.maxHeight)
                    model.onResize(CGSize(width: Self.width, height: height))
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width, height: height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("EngFix", systemImage: "wand.and.sparkles").font(.headline)
                Spacer()
                Button(action: model.onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Đóng")
            }
            switch model.state {
            case .confirm:
                Label("Đoạn này có vẻ chứa key, mật khẩu hoặc số thẻ. Chưa gửi gì đi cả.", systemImage: "lock.shield")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Không gửi", action: model.onClose).buttonStyle(.borderedProminent)
                    Button("Vẫn gửi", action: model.onRetry)
                }
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Đang kiểm tra…").foregroundStyle(.secondary)
                }
            case .failed(let error):
                Text(error).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Thử lại", action: model.onRetry)
                    Button("Cài đặt…", action: model.onSettings)
                }
            case .done(let s, let engine):
                if s.corrected == model.original {
                    Label("Ngữ pháp đã đúng", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    card("Sửa ngữ pháp", s.corrected)
                }
                if s.natural != s.corrected { card("Tự nhiên hơn", s.natural) }
                if !s.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(s.notes.enumerated()), id: \.offset) { _, note in
                            Text("• \(note)").fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                Text(engine == .apple ? "Xử lý trên máy (Apple)" : "Xử lý bởi \(engine.name)")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(highlighted(text)).fixedSize(horizontal: false, vertical: true)
            HStack {
                if model.canReplace {
                    Button("Thay thế") { model.onReplace(text) }.buttonStyle(.borderedProminent).tint(.indigo)
                }
                Button("Copy") { model.onCopy(text) }
            }
            .controlSize(.small).disabled(model.busy)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func highlighted(_ text: String) -> AttributedString {
        TextLogic.diff(old: model.original, new: text).reduce(into: AttributedString()) { out, token in
            var part = AttributedString(token.text)
            if token.changed {
                part.foregroundColor = .green
                part.font = .body.weight(.semibold)
            }
            out += part
        }
    }
}

private struct KeyField: View {
    let account: Keychain.Account
    let placeholder: String
    @State private var key = ""
    @State private var hasKey: Bool
    @State private var status = ""

    init(account: Keychain.Account, placeholder: String) {
        self.account = account
        self.placeholder = placeholder
        _hasKey = State(initialValue: Keychain.load(account) != nil)
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SecureField("API key", text: $key, prompt: Text(hasKey ? "Đã lưu trong Keychain" : placeholder))
        HStack {
            Button("Lưu key") {
                let ok = Keychain.save(trimmed, account)
                status = ok ? "Đã lưu." : "Không lưu được vào Keychain."
                if ok { key = ""; hasKey = true }
            }
            .disabled(trimmed.isEmpty)
            if hasKey {
                Button("Xoá key", role: .destructive) {
                    let ok = Keychain.save("", account)
                    status = ok ? "Đã xoá." : "Không xoá được."
                    if ok { hasKey = false }
                }
            }
            Text(status).foregroundStyle(.secondary)
        }
    }
}

struct SettingsView: View {
    enum Tab { case general, keys }
    @State var tab = Tab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(openKeys: { tab = .keys })
                .tabItem { Label("Chung", systemImage: "gearshape") }.tag(Tab.general)
            KeySettings()
                .tabItem { Label("API key", systemImage: "key") }.tag(Tab.keys)
        }
        .padding(.top, 8)
        .frame(width: 500, height: 560)
    }
}

private struct GeneralSettings: View {
    let openKeys: () -> Void
    @AppStorage(Settings.engineKey) private var engine = EngineChoice.auto.rawValue
    @State private var status = ""
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var trusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Quyền") {
                LabeledContent("Accessibility") {
                    if trusted {
                        Label("Đã cấp", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Mở System Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
                }
            }
            Section("AI") {
                Picker("Engine", selection: $engine) {
                    Text("Tự động").tag(EngineChoice.auto.rawValue)
                    Text("Apple on-device (miễn phí, offline)").tag(EngineChoice.apple.rawValue)
                    Text("Groq (có free tier)").tag(EngineChoice.groq.rawValue)
                    Text("Gemini (có free tier)").tag(EngineChoice.gemini.rawValue)
                    Text("ChatGPT API").tag(EngineChoice.openai.rawValue)
                    Text("Claude API (trả phí)").tag(EngineChoice.claude.rawValue)
                }
                if engine == EngineChoice.auto.rawValue {
                    Text("Thử lần lượt: Apple → Groq → Gemini → ChatGPT → Claude")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LabeledContent("Key cho các engine online") { Button("Quản lý API key…", action: openKeys) }
                LabeledContent("Apple on-device", value: Engine.appleProblem ?? "Sẵn sàng")
            }
            Section {
                HotKeyRecorder()
                Toggle("Mở cùng macOS", isOn: $login).onChange(of: login) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch { status = error.localizedDescription }
                }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            } footer: {
                Text("Văn bản chỉ được gửi tới engine khi bạn bấm vào icon hoặc mục EngFix trong menu chuột phải. Phím tắt chỉ hiện icon.")
            }
        }
        .formStyle(.grouped)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
    }
}

private struct KeySettings: View {
    @AppStorage(Settings.modelKey) private var model = Settings.defaultModel
    @AppStorage(Settings.geminiModelKey) private var geminiModel = Settings.defaultGeminiModel

    var body: some View {
        Form {
            Section("Groq") {
                LabeledContent("Model", value: GroqAPI.model)
                KeyField(account: .groq, placeholder: "gsk_…")
                Link("Lấy key ở Groq Console", destination: URL(string: "https://console.groq.com/keys")!)
            }
            Section {
                Picker("Model", selection: $geminiModel) {
                    ForEach(GeminiAPI.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                KeyField(account: .gemini, placeholder: "Gemini API key")
                Link("Lấy key ở Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
            } header: { Text("Gemini") } footer: {
                Text("Ở free tier, Google được dùng nội dung để cải thiện sản phẩm và có thể có người đọc. Đừng gửi nội dung mật.")
            }
            Section("ChatGPT") {
                LabeledContent("Model", value: OpenAIAPI.model)
                KeyField(account: .openai, placeholder: "sk-…")
                Link("Lấy key ở OpenAI", destination: URL(string: "https://platform.openai.com/account/api-keys")!)
            }
            Section("Claude") {
                Picker("Model", selection: $model) {
                    ForEach(ClaudeAPI.models, id: \.id) { Text($0.name).tag($0.id) }
                }
                KeyField(account: .claude, placeholder: "sk-ant-…")
                Link("Lấy key ở Claude Console", destination: URL(string: "https://platform.claude.com/settings/keys")!)
            }
        }
        .formStyle(.grouped)
    }
}
