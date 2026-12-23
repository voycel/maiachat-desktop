import AppKit
import AuthenticationServices
import MaiaCore
import SwiftUI

/// Explicit AppKit `ASWebAuthenticationSession` coordinator with a real window anchor
/// and shared browser cookies (`prefersEphemeralWebBrowserSession = false`).
///
/// `ASWebAuthenticationSession` invokes its completion handler on a background XPC queue
/// (`com.apple.NSXPCConnection.m-user.com.apple.SafariLaunchAgent`), so session creation and
/// completion-handler execution live strictly in `nonisolated` helpers with zero `@MainActor`
/// lexical capture, preventing Swift 6 executor-assertion crashes (`_swift_task_checkIsolatedSwift`).
private final class GoogleWebAuthController: NSObject, ASWebAuthenticationPresentationContextProviding, @unchecked Sendable {
    @MainActor private var activeSession: ASWebAuthenticationSession?

    @MainActor
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    private final class OnceBox: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, any Error>?

        init(_ continuation: CheckedContinuation<URL, any Error>) {
            self.continuation = continuation
        }

        func resume(_ result: Result<URL, any Error>) {
            lock.lock()
            let cont = continuation
            continuation = nil
            lock.unlock()
            cont?.resume(with: result)
        }
    }

    private nonisolated static func makeSession(
        url: URL,
        callbackScheme: String,
        box: OnceBox
    ) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: callbackScheme
        ) { callbackURL, error in
            if let error {
                box.resume(.failure(error))
            } else if let callbackURL {
                box.resume(.success(callbackURL))
            } else {
                box.resume(.failure(URLError(.badServerResponse)))
            }
        }
    }

    @MainActor
    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        defer { activeSession = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let box = OnceBox(continuation)
            let session = Self.makeSession(url: url, callbackScheme: callbackScheme, box: box)
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            if !session.start() {
                self.activeSession = nil
                box.resume(.failure(URLError(.cannotOpenFile)))
            }
        }
    }
}

/// Entry screen and modal sign-in sheet: lets users open Local Studio immediately with zero auth
/// or sign in to MaiaChat Cloud (email/password, Google PKCE, or self-hosted server).
struct SignInView: View {
    var isSheet: Bool = false

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @ViewState private var email = ""
    @ViewState private var password = ""
    @ViewState private var server = ""
    @ViewState private var busy = false
    @ViewState private var statusNotice: String?
    @ViewState private var error: String?
    @ViewState private var showServer = false
    @ViewState private var authController = GoogleWebAuthController()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.space5) {
            header

            if !isSheet {
                localStudioCard
            }

            cloudCard

            if isSheet {
                HStack {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                }
            }
        }
        .padding(Theme.space6)
        .frame(width: isSheet ? 480 : 520)
        .background(isSheet ? Theme.windowBackground : Color.clear)
        .onAppear {
            if server.isEmpty { server = app.server }
            if server != AppModel.defaultServer.absoluteString { showServer = true }
        }
        .onChange(of: app.signedIn) { _, isSignedIn in
            if isSignedIn && isSheet {
                dismiss()
            }
        }
    }

    private var header: some View {
        HStack(spacing: Theme.space3) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.controlRadius)
                    .fill(Theme.accent)
                    .frame(width: 40, height: 40)
                Image(systemName: "cpu")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(isSheet ? "Sign in to MaiaChat Cloud" : "MaiaChat Studio")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Text(isSheet
                     ? "Connect your agents, rooms, routines and cloud computers alongside local engines"
                     : "Apple Silicon local engines, coding agent loops and cloud computers")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
    }

    private var localStudioCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack(spacing: Theme.space2) {
                StatusDot(color: app.engineStore.liveCount > 0 ? Theme.done : Theme.accent, size: 6)
                Text("Local Studio")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text(localHardwareSummary)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(Theme.textMuted)
            }

            Text("Run all 14 local Apple Silicon engines, manage models across internal SSD and external drives, and code offline with zero account required.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Theme.space2) {
                Button {
                    app.enterLocalStudio(destination: .localEngines)
                } label: {
                    Label("Continue in Local Studio", systemImage: "cpu")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioPrimaryButtonStyle(controlSize: .large))

                Button {
                    app.enterLocalStudio(destination: .codeStudio)
                } label: {
                    Label("Code Studio", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
    }

    private var cloudCard: some View {
        VStack(alignment: .leading, spacing: Theme.space3) {
            HStack {
                Text("MaiaChat Cloud")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("Optional")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.textMuted)
            }

            Button(action: google) {
                Label("Continue with Google", systemImage: "globe")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(busy)

            HStack(spacing: Theme.space2) {
                Rectangle().fill(Theme.hairline).frame(height: 1)
                Text("or email")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textMuted)
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }

            VStack(spacing: Theme.space2) {
                PrivateTextField(title: "Email", text: $email)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.username)
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .onSubmit(signIn)
                if showServer {
                    HStack(spacing: Theme.space2) {
                        TextField("Server", text: $server)
                            .textFieldStyle(.roundedBorder)
                        if server != AppModel.defaultServer.absoluteString {
                            Button("Use maiachat.com") {
                                server = AppModel.defaultServer.absoluteString
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 12))
                        }
                    }
                }
            }

            if server != AppModel.defaultServer.absoluteString && !server.isEmpty {
                Label("Server: \(server)", systemImage: "server.rack")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            if let statusNotice {
                Label(statusNotice, systemImage: "safari")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accentInk)
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.danger)
            }

            HStack {
                Button(showServer ? "Hide server" : "Use another server") { showServer.toggle() }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                Spacer()
                Button(busy ? "Signing in…" : "Sign in", action: signIn)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(busy || email.isEmpty || password.isEmpty)
            }
        }
        .studioCard(padding: Theme.space4, cornerRadius: Theme.cardRadius)
    }

    private var localHardwareSummary: String {
        let mem = app.engineStore.memory
        let live = app.engineStore.liveCount
        if live > 0 {
            return "\(mem.chipName) · \(live) live"
        }
        return String(format: "%@ · %.0f GB UMA", mem.chipName, mem.totalGB)
    }

    private func signIn() {
        guard !email.isEmpty, !password.isEmpty else { return }
        busy = true
        error = nil
        statusNotice = nil
        Task {
            do {
                try await app.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password, server: server)
                if isSheet { dismiss() }
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
            }
            busy = false
        }
    }

    /// PKCE: uses AppKit `ASWebAuthenticationSession` with shared browser cookies, falling back cleanly
    /// to opening the system browser (`maiachat://` callback handled in `AppDelegate`) on any non-cancel failure.
    private func google() {
        busy = true
        error = nil
        statusNotice = nil
        Task {
            defer { busy = false }
            let verifier = PKCE.makeVerifier()
            let startURL: URL
            do {
                guard let url = try app.googleStartURL(challenge: PKCE.challenge(for: verifier), server: server) else {
                    error = "Could not build Google sign-in URL"
                    return
                }
                startURL = url
            } catch {
                self.error = (error as? APIError)?.message ?? error.localizedDescription
                return
            }

            app.pendingGooglePKCEVerifier = verifier

            do {
                let callback = try await authController.authenticate(url: startURL, callbackScheme: "maiachat")
                let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty {
                    app.pendingGooglePKCEVerifier = nil
                    try await app.signInWithGoogle(code: code, verifier: verifier)
                    if isSheet { dismiss() }
                } else {
                    app.pendingGooglePKCEVerifier = nil
                    error = items.first(where: { $0.name == "error" })?.value ?? "Google sign-in didn't finish"
                }
            } catch let failure as ASWebAuthenticationSessionError where failure.code == .canceledLogin {
                app.pendingGooglePKCEVerifier = nil
            } catch let apiError as APIError {
                app.pendingGooglePKCEVerifier = nil
                self.error = apiError.message
            } catch {
                // Non-cancel ASWebAuthenticationSession failure: fall back cleanly to system browser.
                // Keep `app.pendingGooglePKCEVerifier` alive so `AppDelegate.application(_:open:)` finishes PKCE exchange.
                NSWorkspace.shared.open(startURL)
                statusNotice = "Opened Google sign-in in your browser — return here after approving"
            }
        }
    }
}
