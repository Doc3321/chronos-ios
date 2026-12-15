import SwiftUI

/// Welcome: use Chronos on this iPhone (no account), explore it with sample data, or sign in to a Chronos server
/// with the same username + password + "remember me" as the web (POST /ui-api/auth/login).
struct LoginView: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var showSignIn = ProcessInfo.processInfo.environment["CHRONOS_SHOW_SIGNIN"] == "1"
    @State private var username = ""
    @State private var password = ""
    @State private var remember = true
    @State private var busy = false
    @State private var error: String?
    @State private var server = ""
    @State private var showServer = !Config.hasServer
    @FocusState private var focus: Field?

    enum Field { case user, pass, server }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                Spacer(minLength: 60)
                Logo().frame(width: 76, height: 76)
                VStack(spacing: 6) {
                    Text("Chronos").font(.largeTitle.weight(.semibold)).foregroundStyle(Theme.ink1)
                    Text("Your time, in one place.").font(.subheadline).foregroundStyle(Theme.ink3)
                }

                if showSignIn { signInForm } else { choices }

                Button("Privacy policy") { openURL(Links.privacy) }
                    .font(.footnote).foregroundStyle(Theme.ink3)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .midnight()
    }

    private var choices: some View {
        VStack(spacing: 14) {
            choice(icon: "iphone", title: "Use on this iPhone", detail: "A full calendar stored on this device. No account needed.", id: "welcome.local", prominent: true) {
                Task { await store.start(.local) }
            }
            choice(icon: "sparkles.rectangle.stack", title: "Explore with sample data", detail: "See everything Chronos does, with a demo week. Nothing is saved.", id: "welcome.sample") {
                Task { await store.start(.sample) }
            }
            choice(icon: "server.rack", title: "Sign in to a Chronos server", detail: "For people who run their own Chronos hub with Google Calendar sync.", id: "welcome.signin") {
                withAnimation { showSignIn = true }
            }
        }
    }

    private func choice(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey, id: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.title2).foregroundStyle(prominent ? Theme.accent : Theme.ink2).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(Theme.ink1)
                    Text(detail).font(.footnote).foregroundStyle(Theme.ink3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(prominent ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private var signInForm: some View {
        VStack(spacing: 28) {
                VStack(spacing: 12) {
                    if showServer {
                        field(icon: "server.rack") {
                            TextField("Server (e.g. chronos.example.com)", text: $server)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                .focused($focus, equals: .server)
                                .accessibilityIdentifier("login.server")
                        }
                    }
                    field(icon: "person") {
                        TextField("Username", text: $username)
                            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focus, equals: .user).submitLabel(.next)
                            .onSubmit { focus = .pass }
                            .accessibilityIdentifier("login.username")
                    }
                    field(icon: "lock") {
                        SecureField("Password", text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .pass).submitLabel(.go)
                            .onSubmit { Task { await submit() } }
                            .accessibilityIdentifier("login.password")
                    }
                    Toggle(isOn: $remember) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Remember me").foregroundStyle(Theme.ink1)
                            Text("Stay signed in on this iPhone for 30 days").font(.caption).foregroundStyle(Theme.ink3)
                        }
                    }
                    .tint(Theme.accent)
                    .padding(.horizontal, 4).padding(.top, 4)
                    .accessibilityIdentifier("login.remember")
                }

                if let error {
                    Text(error).font(.footnote).foregroundStyle(Theme.danger).multilineTextAlignment(.center)
                        .accessibilityIdentifier("login.error")
                }

                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        if busy { ProgressView().tint(Theme.bg0) }
                        Text(busy ? "Signing in…" : "Sign in").font(.headline)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(busy || username.isEmpty || password.isEmpty)
                .accessibilityIdentifier("login.submit")

                if Config.hasServer && !showServer {
                    Button("Use a different server") { showServer = true }
                        .font(.footnote).foregroundStyle(Theme.ink3)
                }
                Button("Back") { withAnimation { showSignIn = false } }
                    .font(.footnote).foregroundStyle(Theme.ink3)
                    .accessibilityIdentifier("login.back")
        }
    }

    private func field<Content: View>(icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.ink3).frame(width: 20)
            content().foregroundStyle(Theme.ink1)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(Theme.bg2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private func submit() async {
        guard !busy, !username.isEmpty, !password.isEmpty else { return }
        if showServer && !server.isEmpty && !Config.setServer(server) {
            error = L("Enter the server address (https only).")
            return
        }
        guard Config.hasServer else { error = L("Enter the server address (https only)."); return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await store.signIn(username: username.trimmingCharacters(in: .whitespaces), password: password, remember: remember)
            password = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// The Chronos mark: an open ring with an orange core (web/app/icon.svg).
struct Logo: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.22, style: .continuous).fill(Theme.bg2)
                    .overlay(RoundedRectangle(cornerRadius: s * 0.22, style: .continuous).stroke(Theme.line, lineWidth: 1))
                Circle()
                    .trim(from: 0.0, to: 0.8)
                    .stroke(Theme.ink1, style: StrokeStyle(lineWidth: s * 0.09, lineCap: .round))
                    .rotationEffect(.degrees(-50))
                    .frame(width: s * 0.58, height: s * 0.58)
                Circle().fill(Theme.accent).frame(width: s * 0.16, height: s * 0.16)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
