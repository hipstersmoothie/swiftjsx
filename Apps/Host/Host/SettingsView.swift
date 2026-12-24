import SafariServices
import SwiftJSXAgent
import SwiftUI

/// The agent's provider, key and model. Keys go in the Keychain, one per
/// provider; the choice of model in UserDefaults.
struct SettingsView: View {
    @Bindable var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var provider: ProviderConfig
    @State private var key = ""
    @State private var catalog: [ModelPreset] = []
    @State private var catalogError: String?
    @State private var search = ""
    @State private var customURL: String
    @State private var customModel = ""
    @State private var customTools = false
    @State private var customVision = false
    @State private var keyPage: URL?

    init(library: Library) {
        self.library = library
        let settings = library.agentSettings
        _provider = State(initialValue: settings.model?.provider ?? .openRouter)
        _customURL = State(initialValue: settings.customBaseURL ?? "http://localhost:11434/v1")
        if let model = settings.model, model.provider.id == "custom" || model.provider.id == "openai" {
            _customModel = State(initialValue: model.id)
            _customTools = State(initialValue: model.nativeTools)
            _customVision = State(initialValue: model.vision)
        }
    }

    private var chosen: ModelPreset? { library.agentSettings.model }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Picker("Provider", selection: $provider) {
                        ForEach(ProviderConfig.builtIn + [.custom(baseURL: URL(string: customURL) ?? ProviderConfig.openAI.baseURL)]) { p in
                            Text(p.name).tag(p)
                        }
                    }
                    .onChange(of: provider) { loadKey() }
                } footer: {
                    Text(providerNote)
                }

                if provider.id == "custom" {
                    Section("Server") {
                        TextField("Base URL", text: $customURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    }
                }

                if provider.needsKey || provider.id == "custom" {
                    if let guide = KeyGuide.for(provider.id), !APIKeys.has(provider.id) {
                        Section("Get a Key") {
                            ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                                Label(step, systemImage: "\(index + 1).circle")
                            }
                            Button("Open \(guide.site)", systemImage: "safari") { keyPage = guide.url }
                        }
                    }
                    Section {
                        SecureField("API key", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onSubmit(saveKey)
                        HStack {
                            Button("Save Key", action: saveKey).disabled(key.isEmpty)
                            Spacer()
                            // No paste prompt: the system button is the permission.
                            PasteButton(payloadType: String.self) { strings in
                                guard let pasted = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
                                key = pasted
                                saveKey()
                            }
                            .labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
                        }
                        .buttonStyle(.borderless)
                        if APIKeys.has(provider.id) {
                            Button("Remove Key", role: .destructive) {
                                APIKeys.set(nil, for: provider.id)
                                key = ""
                                library.refreshAgentReadiness()
                            }
                        }
                    } header: {
                        Text("Key")
                    } footer: {
                        Text("Stored in this \(Device.noun)'s Keychain. Requests go straight from it to \(provider.name); what you make is billed to this key.")
                    }
                }

                models
                helperSection
                usage
            }.listRowBackground(Brand.card) }
            .brandForm()
            .navigationTitle("AI Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { loadKey() }
            .sheet(item: $keyPage) { url in
                SafariView(url: url).ignoresSafeArea()
            }
            .task(id: provider.id) { await loadCatalog() }
        }
        .fontDesign(.rounded)
    }

    /// What the agent has cost so far, per app, most expensive first (UsageLog, this phone only).
    @ViewBuilder private var usage: some View {
        let entries = UsageLog.all().filter { $0.tokens > 0 }
        if !entries.isEmpty {
            let names = Dictionary(library.allApps.map { ($0.id, $0.manifest.name) }, uniquingKeysWith: { a, _ in a })
            Section {
                ForEach(entries, id: \.appID) { entry in
                    LabeledContent(names[entry.appID] ?? "Deleted app") {
                        Text("\(CreateView.tokens(entry.tokens)) tokens · \(String(format: "$%.2f", entry.cost))").monospacedDigit()
                    }
                }
            } header: {
                Text("Usage")
            } footer: {
                let total = entries.reduce(0) { $0 + $1.cost }
                Text("\(String(format: "$%.2f", total)) in all, estimated from each model's prices (the provider's bill is what counts).")
            }
        }
    }

    /// The helper model: small jobs (naming new apps, ideas for what to ask next).
    @ViewBuilder private var helperSection: some View {
        Section {
            Picker("Helper", selection: Binding(
                get: { library.agentSettings.helperSetting ?? .automatic },
                set: { library.agentSettings.helperSetting = $0 == .automatic ? nil : $0 })) {
                Text("On This \(Device.name)").tag(HelperSetting.automatic)
                Text(ModelPreset.claudeHaiku.name).tag(HelperSetting.model(.claudeHaiku))
                Text(ModelPreset.geminiFlash.name).tag(HelperSetting.model(.geminiFlash))
                Text("Off").tag(HelperSetting.off)
            }
        } header: {
            Text("Helper")
        } footer: {
            switch library.agentSettings.helperSetting ?? .automatic {
            case .automatic:
                Text(OnDeviceProvider.isAvailable
                     ? "Names new apps and suggests what to ask next, with Apple Intelligence on this \(Device.name): free, and nothing leaves it."
                     : "Names new apps and suggests what to ask next. \(OnDeviceProvider.unavailableReason) Pick a model here instead, or leave it: the builder works without a helper.")
            case .off:
                Text("No names or ideas from a helper: the builder names apps itself.")
            case .model(let model):
                Text(APIKeys.has(model.provider.id)
                     ? "Names new apps and suggests what to ask next, with \(model.name) (a fraction of a cent each)."
                     : "\(model.name) needs a \(model.provider.name) key: add one above with that provider picked.")
            }
        }
    }

    private var providerNote: String {
        switch provider.id {
        case "openrouter": "One key for hundreds of models, from many companies."
        case "anthropic": "Claude models, directly from Anthropic."
        case "gemini": "Gemini models, directly from Google."
        case "openai": "OpenAI's models. Type the model's id below."
        default: "Any server that speaks OpenAI's chat completions API: Ollama, LM Studio, or another service."
        }
    }

    @ViewBuilder private var models: some View {
        switch provider.id {
        case "anthropic", "gemini":
            Section("Model") {
                ForEach(ModelPreset.known.filter { $0.provider.id == provider.id }) { row($0) }
            }
        case "openrouter":
            Section {
                TextField("Search models", text: $search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if let catalogError {
                    Text(catalogError).foregroundStyle(.red).font(.footnote)
                } else if catalog.isEmpty {
                    ProgressView()
                }
                ForEach(filtered.prefix(60)) { row($0) }
            } header: {
                Text("Model")
            } footer: {
                Text("Prices are per million tokens, in and out. Models marked “text tools” do worse.")
            }
        default:
            Section("Model") {
                TextField(provider.id == "openai" ? "Model id, like gpt-5" : "Model id, like qwen3-coder", text: $customModel)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Toggle("Native tool calls", isOn: $customTools)
                Toggle("Images (screenshots)", isOn: $customVision)
                Button("Use This Model") { useCustom() }.disabled(customModel.isEmpty)
                if let chosen, chosen.provider.id == provider.id { Text("Using \(chosen.id)").foregroundStyle(.secondary) }
            }
        }
    }

    private var filtered: [ModelPreset] {
        let q = search.lowercased()
        let list = q.isEmpty ? catalog : catalog.filter { $0.name.lowercased().contains(q) || $0.id.lowercased().contains(q) }
        // Rated models, then tool-calling ones, then the rest.
        let rated = list.filter { $0.rating != nil }.sorted { ($0.rating == "great" ? 0 : 1) < ($1.rating == "great" ? 0 : 1) }
        let rest = list.filter { $0.rating == nil }
        return rated + rest.filter(\.nativeTools) + rest.filter { !$0.nativeTools }
    }

    private func row(_ model: ModelPreset) -> some View {
        Button {
            library.agentSettings.model = model
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.name).foregroundStyle(.primary)
                    Text(details(model)).font(.caption).foregroundStyle(.secondary)
                }
                if let label = model.ratingLabel {
                    Badge(text: label, color: model.rating == "great" ? Brand.lime : Brand.yellow)
                }
                Spacer()
                if chosen?.id == model.id && chosen?.provider.id == model.provider.id {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
    }

    private func details(_ model: ModelPreset) -> String {
        var parts: [String] = []
        if let prices = model.prices { parts.append(String(format: "$%.2f / $%.2f", prices.input, prices.output)) }
        parts.append("\(model.contextTokens / 1000)k context")
        if model.vision { parts.append("images") }
        if !model.nativeTools { parts.append("text tools") }
        return parts.joined(separator: " · ")
    }

    private func loadKey() {
        key = APIKeys.get(provider.id) ?? ""
    }

    private func saveKey() {
        APIKeys.set(key, for: provider.id)
        library.refreshAgentReadiness()
    }

    private func useCustom() {
        var config = provider
        if provider.id == "custom", let url = URL(string: customURL) {
            config = .custom(baseURL: url, needsKey: false)
            library.agentSettings.customBaseURL = customURL
        }
        var model = ModelPreset.unknown(customModel, provider: config)
        model.nativeTools = customTools
        model.vision = customVision
        if provider.id == "openai" { model.contextTokens = 128_000; model.maxOutputTokens = 16_000 }
        library.agentSettings.model = model
    }

    private func loadCatalog() async {
        guard provider.id == "openrouter", catalog.isEmpty else { return }
        do {
            catalog = try await OpenRouterCatalog.load()
            catalogError = nil
        } catch {
            catalogError = "Couldn't load OpenRouter's models: \(error.localizedDescription)"
        }
    }
}

/// How to get a key, for people who've never made one.
struct KeyGuide {
    let site: String
    let url: URL
    let steps: [String]

    static func `for`(_ provider: String) -> KeyGuide? {
        switch provider {
        case "openrouter":
            KeyGuide(site: "OpenRouter", url: URL(string: "https://openrouter.ai/settings/keys")!, steps: [
                "Sign in to OpenRouter (Apple or Google works).",
                "Add a few dollars of credit. That goes a long way: gadgets start at about a cent.",
                "Create a key, copy it, and come back here to paste it.",
            ])
        case "anthropic":
            KeyGuide(site: "the Claude Console", url: URL(string: "https://platform.claude.com/settings/keys")!, steps: [
                "Sign in to the Claude Console.",
                "Add a few dollars of credit under Billing.",
                "Create a key, copy it, and come back here to paste it.",
            ])
        case "gemini":
            KeyGuide(site: "Google AI Studio", url: URL(string: "https://aistudio.google.com/apikey")!, steps: [
                "Sign in to Google AI Studio with a Google account.",
                "Set up billing for the key's project: the free tier's limits are too low for building apps.",
                "Create an API key, copy it, and come back here to paste it.",
            ])
        case "openai":
            KeyGuide(site: "OpenAI", url: URL(string: "https://platform.openai.com/api-keys")!, steps: [
                "Sign in to the OpenAI platform and add credit under Billing.",
                "Create a secret key, copy it, and come back here to paste it.",
            ])
        default: nil
        }
    }
}

/// The in-app browser, so signing in to make a key doesn't leave the app.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// The privacy policy, support and version (App Review wants the policy in the app).
struct AboutSection: View {
    @State private var page: URL?

    var body: some View {
        Section("About") {
            Button { page = URL(string: "https://gadg.at/privacy") } label: { Label("Privacy Policy", systemImage: "hand.raised") }.foregroundStyle(.primary)
            Button { page = URL(string: "https://gadg.at/support") } label: { Label("Support", systemImage: "questionmark.bubble") }.foregroundStyle(.primary)
            LabeledContent { Text(Self.version) } label: { Label("Version", systemImage: "info.circle") }
        }
        .sheet(item: $page) { SafariView(url: $0).ignoresSafeArea() }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
}
