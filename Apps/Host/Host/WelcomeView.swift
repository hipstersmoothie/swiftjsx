import AuthenticationServices
import SwiftJSXAtproto
import SwiftJSXHost
import SwiftUI

/// First launch: what gadg.at is in three pages (make it, use it, share it), then
/// signing in, which can wait ("Not Now").
struct WelcomeView: View {
    @Bindable var account: GadgatAccount
    @Environment(\.dismiss) private var dismiss
    // Automation: --welcome <page> opens on that page (for screenshots).
    @State private var page = ProcessInfo.processInfo.arguments.firstIndex(of: "--welcome")
        .flatMap { i in ProcessInfo.processInfo.arguments.dropFirst(i + 1).first.flatMap { Int($0) } } ?? 0

    private static let pages: [Page] = [
        Page(title: "Say it.\nIt gets built.",
             text: "Describe a little app, like a habit tracker or a party game, and it's built right on your \(Device.noun).",
             art: .make),
        Page(title: "Yours, all over\nyour \(Device.noun).",
             text: "Gadgets work offline, and show up as widgets, in Shortcuts and in Control Center.",
             art: .use),
        Page(title: "Share it with\nyour people.",
             text: "Send a gadget to friends or a group. Everyone's data stays in their own account.",
             art: .share),
    ]
    private var last: Int { Self.pages.count }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if page < last {
                    Button("Skip") { withAnimation(.snappy) { page = last } }
                        .font(.system(.body, design: .rounded, weight: .semibold))
                        .foregroundStyle(Brand.muted)
                }
            }
            .frame(height: 44)
            .padding(.horizontal, 24)

            TabView(selection: $page) {
                ForEach(Array(Self.pages.enumerated()), id: \.offset) { index, page in
                    PageView(page: page).tag(index)
                }
                WelcomeSignIn(account: account) { dismiss() }.tag(last)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 8) {
                ForEach(0...last, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Brand.ink : Brand.ink.opacity(0.2))
                        .frame(width: index == page ? 22 : 8, height: 8)
                }
            }
            .animation(.snappy, value: page)
            .padding(.vertical, 16)
            .accessibilityHidden(true)

            // Kept in place on the last page (hidden), so the dots don't move.
            Button { withAnimation(.snappy) { page = min(page + 1, last) } } label: {
                PillLabel(title: "Continue", systemImage: "arrow.right", trailing: true)
            }
            .buttonStyle(.sticker)
            .frame(maxWidth: 440)
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
            .opacity(page < last ? 1 : 0)
            .disabled(page == last)
            .accessibilityHidden(page == last)
            .animation(.easeOut(duration: 0.2), value: page)
        }
        .background { DotGrid() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .sensoryFeedback(.selection, trigger: page)
    }

    struct Page {
        let title: String
        let text: String
        let art: Art
        enum Art { case make, use, share }
    }

    private struct PageView: View {
        let page: Page

        var body: some View {
            CenteredScroll { VStack(spacing: 28) {
                art.frame(height: 260)
                    .dynamicTypeSize(.large)
                    .accessibilityHidden(true)
                VStack(spacing: 14) {
                    Text(page.title)
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Brand.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(page.text)
                        .font(.system(.body, design: .rounded))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Brand.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 32)
            }.padding(.vertical, 8) }
        }

        @ViewBuilder private var art: some View {
            switch page.art {
            case .make:
                ZStack {
                    Floating(symbol: "flame.fill", color: "#FF6B35", size: 62, angle: -12, delay: 0).offset(x: -112, y: -70)
                    Floating(symbol: "metronome.fill", color: "pink", size: 56, angle: 10, delay: 0.6).offset(x: 116, y: -84)
                    Floating(symbol: "fork.knife", color: "green", size: 54, angle: 8, delay: 1.2).offset(x: -104, y: 84)
                    Floating(symbol: "square.grid.2x2.fill", color: "lime", size: 58, angle: -9, delay: 1.8).offset(x: 110, y: 78)
                    BrandMark().frame(width: 128, height: 128)
                        .rotationEffect(.degrees(-6))
                        .phaseAnimator([false, true]) { mark, up in
                            mark.scaleEffect(up ? 1.04 : 0.98)
                        } animation: { _ in .easeInOut(duration: 1.6) }
                }
            case .use:
                ZStack {
                    WidgetCard().rotationEffect(.degrees(-4)).offset(x: -40, y: -6)
                    Floating(symbol: "checklist", color: "blue", size: 64, angle: 9, delay: 0.3).offset(x: 96, y: -78)
                    Floating(symbol: "sparkles", color: "#1E2A78", size: 58, angle: -10, delay: 0.9).offset(x: 104, y: 70)
                    Floating(symbol: "camera.viewfinder", color: "teal", size: 50, angle: 6, delay: 1.5).offset(x: -118, y: 96)
                }
            case .share:
                ZStack {
                    ForEach(Array(Self.people.enumerated()), id: \.offset) { index, person in
                        Text(person.0)
                            .font(.system(size: 40))
                            .frame(width: 78, height: 78)
                            .background(Color(manifest: person.1), in: Circle())
                            .overlay(Circle().strokeBorder(Brand.onColor, lineWidth: 2.5))
                            .background(Circle().fill(Brand.shadow).offset(x: 4, y: 4))
                            .offset(x: CGFloat(index - 1) * 62, y: index == 1 ? -14 : 8)
                            .phaseAnimator([false, true]) { view, up in
                                view.offset(y: up ? -5 : 5)
                            } animation: { _ in .easeInOut(duration: 2.2).delay(Double(index) * 0.4) }
                    }
                    Floating(symbol: "books.vertical.fill", color: "orange", size: 58, angle: -8, delay: 0.5).offset(x: 0, y: -108)
                    Text("Book Club")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Brand.onColor)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .sticker(cornerRadius: 999, fill: Brand.lime, lift: 3)
                        .rotationEffect(.degrees(-3))
                        .offset(y: 96)
                }
            }
        }

        private static let people = [("🦊", "#FFD23F"), ("🐙", "#A78BFA"), ("🐸", "#2EC4B6")]
    }

    /// A gadget's icon bobbing gently, tilted, like the site's floating tiles.
    private struct Floating: View {
        let symbol: String
        let color: String
        let size: CGFloat
        let angle: Double
        let delay: Double

        var body: some View {
            AppIcon(icon: .init(symbol: symbol, color: color))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(angle))
                .phaseAnimator([false, true]) { icon, up in
                    icon.offset(y: up ? -6 : 6)
                } animation: { _ in .easeInOut(duration: 2.5).delay(delay) }
        }
    }

    /// A widget, as a gadget's would be on the Home Screen.
    private struct WidgetCard: View {
        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "flame.fill").foregroundStyle(Color(hex: 0xFF6B35))
                    Text("Habits").font(.system(.caption, design: .rounded, weight: .bold))
                }
                Spacer(minLength: 0)
                Text("12").font(.system(size: 44, weight: .bold, design: .rounded))
                Text("day streak").font(.system(.caption, design: .rounded)).foregroundStyle(Brand.muted)
            }
            .foregroundStyle(Brand.ink)
            .padding(14)
            .frame(width: 150, height: 150, alignment: .leading)
            .sticker(cornerRadius: 30, lift: 5)
        }
    }
}

/// The last page: sign in with an atproto handle, or not now.
private struct WelcomeSignIn: View {
    @Bindable var account: GadgatAccount
    var done: () -> Void
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var handle = ""
    @State private var signingIn = false
    @FocusState private var focused: Bool

    var body: some View {
        CenteredScroll { VStack(spacing: 20) {
            BrandMark().frame(width: 76, height: 76).rotationEffect(.degrees(-6))
            VStack(spacing: 10) {
                Text("Keep it in your\nown account.")
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Brand.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Sign in to sync your gadgets' data across your devices and share with friends. Until then, everything stays on this \(Device.noun).")
                    .font(.system(.subheadline, design: .rounded))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "at").foregroundStyle(Brand.muted)
                    TextField("you.bsky.social", text: $handle)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit(signIn)
                        .accessibilityIdentifier("handle")
                }
                .font(.system(.body, design: .rounded))
                .padding(.horizontal, 16).padding(.vertical, 14)
                .sticker(cornerRadius: 16, lift: 3)

                Button(action: signIn) {
                    PillLabel(title: signingIn ? "Signing In…" : "Sign In", systemImage: signingIn ? nil : "person.crop.circle.badge.checkmark")
                }
                .buttonStyle(.sticker)
                .disabled(handle.isEmpty || signingIn)
                .opacity(handle.isEmpty ? 0.6 : 1)
                .accessibilityIdentifier("signIn")

                if let error = account.error {
                    Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
            }
            .padding(.top, 6)
            VStack(spacing: 10) {
                Link(destination: URL(string: "https://bsky.app")!) {
                    Text("No account? Make one on Bluesky, free.").underline()
                }
                .font(.system(.footnote, design: .rounded, weight: .medium))
                .foregroundStyle(Brand.ink)
                Button("Not Now", action: done)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .foregroundStyle(Brand.muted)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 8) }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: account.isSignedIn) { if account.isSignedIn { done() } }
    }

    private func signIn() {
        guard !handle.isEmpty, !signingIn else { return }
        focused = false
        signingIn = true
        account.error = nil
        Task {
            defer { signingIn = false }
            do {
                try await account.signIn(handle, webAuth: webAuth)
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                return
            } catch {
                account.error = readable(error)
            }
        }
    }
}
