import AppKit
import MaiaCore
import SwiftUI

/// An agent's cloud computer, live: watch it, or take over, click, scroll and type, then hand back.
/// Supports both standalone window mode and docked split-pane (`isEmbedded: true`) mode.
struct ComputerView: View {
    let route: ComputerRoute
    var isEmbedded: Bool = false

    @Environment(AppModel.self) private var app
    @ViewState private var state: ComputerState?
    @ViewState private var screen: NSImage?
    @ViewState private var typing = ""
    @ViewState private var address = ""
    @ViewState private var busy = false
    @ViewState private var notice: String?
    @ViewState private var pollError: String?

    private var base: String { "/api/bots/\(route.computerId)/computer" }
    private var yours: Bool { state?.userHasControl == true }

    var body: some View {
        let content = VStack(spacing: isEmbedded ? 10 : 12) {
            HStack(spacing: 8) {
                Image(systemName: pollError != nil ? "wifi.exclamationmark" : "globe")
                    .foregroundStyle(pollError != nil ? Theme.danger : Theme.textSecondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(state?.title ?? state?.url.flatMap { URL(string: $0)?.host() } ?? "No page open")
                        .font(.system(size: isEmbedded ? 13 : 14, weight: .medium))
                        .lineLimit(1)
                    if let url = state?.url {
                        Text(url)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if let pollError {
                        Text(pollError)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.danger)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Text(statusText)
                    .font(.system(size: 11))
                    .foregroundStyle(pollError != nil ? Theme.danger : yours ? Theme.needsYou : Theme.textSecondary)
                if pollError != nil {
                    Button("Retry") { Task { await fetchOnce() } }
                        .controlSize(.small)
                }
                if isEmbedded {
                    embeddedControlButton
                }
            }
            screenView
            Text("Click the screen to interact. Hand back when finished so \(route.name) can continue.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textMuted)
            if yours { controls }
        }
        .padding(isEmbedded ? 12 : 16)
        .overlay(alignment: .bottom) { NoticeBar(text: $notice) }
        .task { await poll() }

        if isEmbedded {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.windowBackground)
        } else {
            content
                .frame(minWidth: 640, minHeight: 520)
                .navigationTitle("\(route.name)'s computer")
                .toolbar {
                    ToolbarItemGroup {
                        if yours {
                            Button("Hand Back", systemImage: "arrow.uturn.backward.circle") { act(["action": "hand_back"]) }
                        } else if state?.isRunning == true {
                            Button("Take Over", systemImage: "hand.point.up.left") { act(["action": "take_over"]) }
                        } else if state != nil {
                            Button("Wake & Take Over", systemImage: "power") { act(["action": "take_over"]) }
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var embeddedControlButton: some View {
        if yours {
            Button("Hand Back") { act(["action": "hand_back"]) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        } else if state?.isRunning == true {
            Button("Take Over") { act(["action": "take_over"]) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        } else if state != nil {
            Button("Wake") { act(["action": "take_over"]) }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var statusText: String {
        if pollError != nil && state == nil { return "Cannot reach \(app.api.serverLabel)" }
        guard let state else { return "Connecting…" }
        if !state.isRunning { return "Asleep" }
        return yours ? "You have control" : "\(route.name) is using it"
    }

    private var screenView: some View {
        GeometryReader { geometry in
            ZStack {
                RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.codeBackground)
                if let screen {
                    Image(nsImage: screen)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .accessibilityLabel("Live screen of \(route.name)'s computer")
                } else if let pollError, state == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "wifi.slash").font(.title2).foregroundStyle(Theme.textMuted)
                        Text("Could not connect to \(app.api.serverLabel)").font(.headline)
                        Text(pollError).font(.callout).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                        Button("Retry Connection") { Task { await fetchOnce() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(20)
                } else {
                    VStack(spacing: 6) {
                        Text(state?.isRunning == true ? "Loading screen…" : "Cloud Computer is asleep")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                        if state?.isRunning != true {
                            Text("Persistent Linux cloud sandbox for background runs & browser automation — click Wake to watch or Take Over to interact")
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.textMuted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 300)
                        }
                    }
                    .padding(Theme.space4)
                }
            }
            .contentShape(.rect)
            .onTapGesture { location in click(at: location, in: geometry.size) }
        }
        .clipShape(.rect(cornerRadius: Theme.controlRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("Go to URL (https://…)", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(openURL)
                Button("Open") { openURL() }.disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            HStack(spacing: 10) {
                Button("Back", systemImage: "chevron.backward") { act(["action": "back"]) }
                Button("Scroll Up", systemImage: "arrow.up") { act(["action": "scroll", "direction": "up"]) }
                Button("Scroll Down", systemImage: "arrow.down") { act(["action": "scroll", "direction": "down"]) }
                TextField("Type and press Return", text: $typing)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(typeAndEnter)
                Button("Send Text", systemImage: "return", action: typeAndEnter).disabled(typing.isEmpty)
            }
            .labelStyle(.iconOnly)
        }
        .disabled(busy)
    }

    private func openURL() {
        var target = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return }
        if !target.contains("://") { target = "https://\(target)" }
        act(["action": "open", "url": target])
        address = ""
    }

    private func fetchOnce() async {
        do {
            let envelope: ComputerState.Envelope = try await app.api.get(base)
            state = envelope.computer
            pollError = nil
            if state?.isRunning == true,
               let data = try? await app.api.bytes("\(base)/screen"),
               let image = NSImage(data: data) {
                screen = image
            }
        } catch {
            pollError = (error as? APIError)?.message ?? error.localizedDescription
        }
    }

    private func poll() async {
        while !Task.isCancelled {
            await fetchOnce()
            try? await Task.sleep(for: .seconds(pollError == nil ? 1 : 4))
        }
    }

    private func click(at location: CGPoint, in size: CGSize) {
        guard yours, let screen, let point = ScreenGeometry.normalized(location, in: size, image: screen.size) else { return }
        act(["action": "click", "x": point.x, "y": point.y])
    }

    private func typeAndEnter() {
        guard !typing.isEmpty else { return }
        act(["action": "type", "text": typing], ["action": "press", "key": "Enter"])
        typing = ""
    }

    private func act(_ bodies: [String: Any]...) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                for body in bodies {
                    let envelope: ComputerState.Envelope = try await app.api.send("POST", base, body: body)
                    state = envelope.computer ?? state
                }
            } catch {
                notice = error.localizedDescription
            }
            busy = false
        }
    }
}
