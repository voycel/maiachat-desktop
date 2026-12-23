import SwiftUI

/// An agent's emoji on its colour, with a ring that shows what it is doing (DESIGN.md "Motion").
struct AgentAvatar: View {
    enum Status { case idle, working, needsYou, done, blocked }

    let emoji: String?
    let color: String?
    var status = Status.idle
    var size: CGFloat = 32

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var turning = false

    var body: some View {
        Text(emoji ?? "🤖")
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(Theme.agent(color).opacity(0.18), in: .circle)
            .overlay { ring }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var ring: some View {
        let width = max(2, size / 14)
        switch status {
        case .idle:
            EmptyView()
        case .working:
            Circle()
                .trim(from: 0, to: reduceMotion ? 1 : 0.3)
                .stroke(Theme.working, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .padding(-width)
                .rotationEffect(.degrees(turning ? 360 : 0))
                .animation(reduceMotion ? nil : .linear(duration: 1.2).repeatForever(autoreverses: false), value: turning)
                .onAppear { turning = true }
        case .needsYou:
            Circle().stroke(Theme.needsYou, lineWidth: width).padding(-width)
        case .done:
            Circle().stroke(Theme.done, lineWidth: width).padding(-width)
        case .blocked:
            Circle().stroke(Color.red, lineWidth: width).padding(-width)
        }
    }
}
