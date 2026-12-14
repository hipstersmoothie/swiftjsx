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
            Form {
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
                    Section {
                        SecureField("API key", text: $key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onSubmit(saveKey)
                        Button("Save Key", action: saveKey).disabled(key.isEmpty)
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
                        Text("Stored in this phone's Keychain. Requests go straight from the phone to \(provider.name); the agent's usage is billed to this key.")
                    }
                }

                models
            }
            .navigationTitle("Agent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task { loadKey() }
            .task(id: provider.id) { await loadCatalog() }
        }
    }

    private var providerNote: String {
        switch provider.id {
        case "openrouter": "One key for hundreds of models, from many companies."
        case "anthropic": "Claude models, directly from Anthropic."
        case "openai": "OpenAI's models. Type the model's id below."
        default: "Any server that speaks OpenAI's chat completions API: Ollama, LM Studio, or another service."
        }
    }

    @ViewBuilder private var models: some View {
        switch provider.id {
        case "anthropic":
            Section("Model") {
                ForEach(ModelPreset.known.filter { $0.provider.id == "anthropic" }) { row($0) }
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
                Text("Prices are per million tokens, in and out. Models without tool calls use a text protocol and do worse.")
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
        // Tool-calling models first.
        return list.filter(\.nativeTools) + list.filter { !$0.nativeTools }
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
