import AppKit
import MaiaCore
import Observation
import SwiftUI
import WebKit

/// Controller bridging SwiftUI toolbar controls with an embedded `WKWebView`.
@Observable @MainActor
final class StudioWebPreviewController {
    weak var webView: WKWebView?
    var canGoBack = false
    var canGoForward = false
    var isLoading = false
    var currentURL: URL?
    var lastError: String?

    func load(_ url: URL) {
        lastError = nil
        currentURL = url
        guard let webView else { return }
        if webView.url?.absoluteString != url.absoluteString {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    func reload() {
        lastError = nil
        if let webView {
            if webView.url != nil {
                webView.reload()
            } else if let currentURL {
                webView.load(URLRequest(url: currentURL))
            }
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
}

/// Built-in `WKWebView` preview pane for the Code Studio Right Utility Dock.
/// Automatically tracks localhost / 127.0.0.1 URLs detected in agent tool & terminal output.
struct StudioWebPreviewView: View {
    @Binding var urlString: String
    let detectedURL: URL?
    let onCommitURL: (String) -> Void

    @ViewState private var controller = StudioWebPreviewController()

    private var activeURL: URL? {
        if let detectedURL { return detectedURL }
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        return URL(string: normalized)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            if controller.isLoading {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
                    .frame(height: 2)
            } else {
                Divider().overlay(Theme.hairline)
            }

            if let errorText = controller.lastError {
                HStack(spacing: Theme.space2) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.working)
                    Text(errorText)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Retry") {
                        controller.reload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, Theme.space3)
                .padding(.vertical, 6)
                .background(Theme.working.opacity(0.09))
                Divider().overlay(Theme.hairline)
            }

            if let targetURL = activeURL {
                StudioWKWebViewRepresentable(
                    url: targetURL,
                    controller: controller,
                    onURLChanged: { newURL in
                        let abs = newURL.absoluteString
                        if urlString != abs {
                            urlString = abs
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyState
            }
        }
        .background(Theme.windowBackground)
        .onChange(of: detectedURL) { _, newURL in
            if let newURL {
                urlString = newURL.absoluteString
                controller.load(newURL)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button {
                controller.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(!controller.canGoBack)
            .help("Back")

            Button {
                controller.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(!controller.canGoForward)
            .help("Forward")

            Button {
                if let url = activeURL {
                    controller.load(url)
                } else {
                    controller.reload()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(activeURL == nil)
            .help("Reload preview")

            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textMuted)
                TextField("http://127.0.0.1:8000", text: $urlString)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: .monospaced))
                    .onSubmit {
                        commitAndLoad()
                    }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.raisedBackground, in: RoundedRectangle(cornerRadius: Theme.tagRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.tagRadius)
                    .strokeBorder(Theme.hairline, lineWidth: 0.75)
            )

            Button {
                if let url = activeURL {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(activeURL == nil)
            .help("Open in default browser")
        }
        .padding(.horizontal, Theme.space3)
        .padding(.vertical, 7)
        .background(Theme.cardBackground)
    }

    private var emptyState: some View {
        VStack(spacing: Theme.space3) {
            Spacer()
            Image(systemName: "globe")
                .font(.system(size: 24))
                .foregroundStyle(Theme.textMuted)
            Text("Live local web preview")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
            Text("Start a dev server in Terminal or via the coding agent — localhost and 127.0.0.1 URLs are detected automatically, or enter a URL above.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)

            HStack(spacing: Theme.space2) {
                ForEach(["http://127.0.0.1:8000", "http://localhost:3000", "http://localhost:5173"], id: \.self) { sample in
                    Button(sample.replacingOccurrences(of: "http://", with: "")) {
                        urlString = sample
                        commitAndLoad()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .font(.system(size: 10.5, design: .monospaced))
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.space4)
    }

    private func commitAndLoad() {
        onCommitURL(urlString)
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.contains("://") ? trimmed : "http://\(trimmed)"
        if let url = URL(string: normalized) {
            controller.load(url)
        }
    }
}

private struct StudioWKWebViewRepresentable: NSViewRepresentable {
    let url: URL
    let controller: StudioWebPreviewController
    let onURLChanged: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onURLChanged: onURLChanged)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        controller.webView = webView
        context.coordinator.lastLoadedURL = url
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        controller.webView = webView
        if context.coordinator.lastLoadedURL != url {
            context.coordinator.lastLoadedURL = url
            webView.load(URLRequest(url: url))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: StudioWebPreviewController
        let onURLChanged: (URL) -> Void
        var lastLoadedURL: URL?

        init(controller: StudioWebPreviewController, onURLChanged: @escaping (URL) -> Void) {
            self.controller = controller
            self.onURLChanged = onURLChanged
        }

        @MainActor
        private func syncNavigationState(_ webView: WKWebView) {
            controller.canGoBack = webView.canGoBack
            controller.canGoForward = webView.canGoForward
            controller.isLoading = webView.isLoading
            if let current = webView.url {
                controller.currentURL = current
                onURLChanged(current)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            Task { @MainActor in
                controller.lastError = nil
                syncNavigationState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                controller.lastError = nil
                syncNavigationState(webView)
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                controller.isLoading = false
                controller.lastError = error.localizedDescription
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            if nsErr.code == NSURLErrorCancelled { return }
            Task { @MainActor in
                controller.isLoading = false
                controller.lastError = error.localizedDescription
            }
        }
    }
}
