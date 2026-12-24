import SwiftJSXAgent
import SwiftJSXHost
import SwiftUI

/// Connecting an AI, the first time a gadget is made (or changed) without one: where to get
/// a key, step by step, a check that it works, and how good or cheap to go. Everything else
/// (other providers, any model) is in Settings.
struct AgentSetupView: View {
    @Bindable var library: Library
    let reason: Library.SetupReason
    @Environment(\.dismiss) private var dismiss
    // Automation: --setup <provider> opens on its page (for screenshots).
    @State private var provider: ProviderConfig? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--setup"), i + 1 < args.count else { return nil }
        return ProviderConfig.builtIn.first { $0.id == args[i + 1] }
    }()
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            CenteredScroll {
                VStack(spacing: 24) {
                    BrandMark().frame(width: 84, height: 84).rotationEffect(.degrees(-6))
                    VStack(spacing: 10) {
                        Text("Connect an AI")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .foregroundStyle(Brand.ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("You describe a gadget and an AI builds it. Bring your own: you pay its company directly, from about a cent a gadget, and always see what each one cost.")
                            .foregroundStyle(Brand.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)
                    VStack(spacing: 14) {
                        choice(.openRouter, "OpenRouter", "Sign up with Apple or Google. One account for every AI model.", "point.3.connected.trianglepath.dotted", Brand.purple, badge: "Easiest")
                        choice(.anthropic, "Claude", "Straight from Anthropic, with an account on the Claude Console.", "asterisk", Brand.orange)
                    }
                    VStack(spacing: 4) {
                        if reason.isNew {
                            Button("Watch a Demo First") { library.finishSetup(demo: true) }
                                .frame(minHeight: 44)
                        }
                        Button("Use Another Provider…") { showSettings = true }
                            .frame(minHeight: 44)
                            .foregroundStyle(Brand.muted)
                    }
                    .fontWeight(.semibold)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
            .background { DotGrid() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not Now") { dismiss() }.tint(Brand.ink) }
            }
            .navigationDestination(item: $provider) { provider in
                ConnectView(library: library, provider: provider)
            }
        }
        .fontDesign(.rounded)
        .tint(Brand.accent)
        .sheet(isPresented: $showSettings, onDismiss: {
            if library.agentReady != nil { library.finishSetup() }
        }) { SettingsView(library: library) }
    }

    private func choice(_ provider: ProviderConfig, _ name: String, _ text: String, _ symbol: String, _ color: Color, badge: String? = nil) -> some View {
        Button { self.provider = provider } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Brand.onColor)
                    .frame(width: 44, height: 44)
                    .sticker(cornerRadius: 13, fill: color, lift: 2, line: 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(name).font(.headline).foregroundStyle(Brand.ink)
                        if let badge { Badge(text: badge) }
                    }
                    Text(text).font(.subheadline).foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Brand.ink)
            }
            .padding(14)
            .sticker(cornerRadius: 20)
        }
        .buttonStyle(.sticker)
        .accessibilityIdentifier("setup-\(provider.id)")
    }
}

/// A small lime label ("Easiest", "Best results").
struct Badge: View {
    let text: String
    var color: Color = Brand.lime

    var body: some View {
        Text(text)
            .font(.system(.caption2, design: .rounded, weight: .bold))
            .foregroundStyle(Brand.onColor)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color, in: Capsule())
            .overlay(Capsule().strokeBorder(Brand.ink, lineWidth: 1.5))
    }
}

/// Getting a key from `provider`, pasting it, and picking a model.
private struct ConnectView: View {
    @Bindable var library: Library
    let provider: ProviderConfig
    @State private var page: URL?
    @State private var checking = false
    @State private var problem: String?
    @State private var connected = false
    @State private var typing = false
    @State private var typed = ""
    @State private var best = false

    private var guide: KeyGuide? { KeyGuide.for(provider.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(connected ? "You're connected" : "Get your key")
                    .font(.system(.largeTitle, weight: .bold))
                    .foregroundStyle(Brand.ink)
                    .accessibilityAddTraits(.isHeader)
                if connected { chooseModel } else { getKey }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background { DotGrid() }
        .navigationTitle(provider.id == "anthropic" ? "Claude" : provider.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $page) { SafariView(url: $0).ignoresSafeArea() }
        .animation(.snappy, value: connected)
        .animation(.snappy, value: problem)
        .sensoryFeedback(.success, trigger: connected) { _, now in now }
        .sensoryFeedback(.error, trigger: problem) { _, now in now != nil }
        .onAppear { if APIKeys.has(provider.id) || ProcessInfo.processInfo.arguments.contains("--connected") { connected = true } }
    }

    @ViewBuilder private var getKey: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array((guide?.steps ?? []).enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(index + 1)")
                        .font(.headline)
                        .foregroundStyle(Brand.onColor)
                        .frame(width: 32, height: 32)
                        .sticker(cornerRadius: 10, fill: [Brand.yellow, Brand.teal, Brand.pink][index % 3], lift: 2, line: 2)
                        .accessibilityLabel("Step \(index + 1)")
                    Text(step).foregroundStyle(Brand.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        Button { page = guide?.url } label: {
            PillLabel(title: "Open \(guide?.site ?? provider.name)", systemImage: "safari", color: Brand.yellow)
        }
        .buttonStyle(.sticker)
        VStack(alignment: .leading, spacing: 12) {
            Text("Copied it?").font(.headline).foregroundStyle(Brand.ink)
            if checking {
                HStack(spacing: 10) { ProgressView(); Text("Checking your key…").foregroundStyle(Brand.muted) }
                    .frame(minHeight: 44)
            } else {
                HStack(spacing: 16) {
                    // The system's button: tapping it is the permission to paste.
                    PasteButton(payloadType: String.self) { strings in
                        if let key = strings.first { Task { @MainActor in await connect(key) } }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .tint(Brand.accent)
                    if !typing {
                        Button("Type It Instead") { typing = true }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                }
                if typing {
                    SecureField("API key", text: $typed)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { Task { await connect(typed) } }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .sticker(cornerRadius: 14, lift: 2, line: 2)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Brand.ink)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sticker(cornerRadius: 14, fill: Brand.butter, lift: 2, line: 2)
            }
            Text("Your key stays in this \(Device.noun)'s Keychain. gadg.at never sees it: your \(Device.noun) talks to \(provider.name) directly.")
                .font(.footnote).foregroundStyle(Brand.muted)
        }
    }

    @ViewBuilder private var chooseModel: some View {
        Text("How should it build? You can change this any time in Account.")
            .foregroundStyle(Brand.muted)
        VStack(spacing: 14) {
            model(false, "Quick and cheap", "Claude Haiku. Great for most gadgets, at about a cent each.", "hare.fill", Brand.teal)
            model(true, "Best results", "Claude Opus. For games and bigger ideas, often 20 to 60 cents each.", "sparkles", Brand.pink)
        }
        Button {
            let pick: ModelPreset = best ? .claudeOpus : .claudeHaiku
            library.agentSettings.model = provider.id == "openrouter" ? pick.onOpenRouter : pick
            library.finishSetup()
        } label: {
            PillLabel(title: "Start Making", systemImage: "arrow.right", trailing: true)
        }
        .buttonStyle(.sticker)
        .accessibilityIdentifier("setupDone")
    }

    private func model(_ isBest: Bool, _ name: String, _ text: String, _ symbol: String, _ color: Color) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { best = isBest } } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(Brand.onColor)
                    .frame(width: 42, height: 42)
                    .sticker(cornerRadius: 12, fill: color, lift: 2, line: 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline).foregroundStyle(Brand.ink)
                    Text(text).font(.subheadline).foregroundStyle(Brand.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: best == isBest ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(best == isBest ? Brand.accent : Brand.muted)
            }
            .padding(14)
            .sticker(cornerRadius: 20, fill: best == isBest ? Brand.butter : Brand.card)
        }
        .buttonStyle(.sticker)
        .accessibilityAddTraits(best == isBest ? .isSelected : [])
    }

    private func connect(_ text: String) async {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !checking else { return }
        checking = true
        problem = nil
        let result = await KeyCheck.check(key, for: provider)
        checking = false
        switch result {
        case .works:
            guard APIKeys.set(key, for: provider.id) else {
                problem = "Your key works, but it couldn't be saved on this \(Device.noun)."
                return
            }
            connected = true
        case .noCredit:
            APIKeys.set(key, for: provider.id)
            problem = "Your key works, but the account has no credit yet. Add a few dollars at \(guide?.site ?? provider.name), then paste it again."
        case .rejected:
            problem = "\(provider.name) didn't accept that key. Copy the whole key and paste it again."
        case .unknown(let why):
            problem = "Couldn't check the key: \(why) Try again in a moment."
        }
    }
}
