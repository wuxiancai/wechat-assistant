import SwiftUI

struct ConnectionStatusView: View {
    let state: ConnectionState

    var body: some View {
        Label(state.title, systemImage: icon)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .help(state.title)
    }

    private var icon: String {
        switch state {
        case .connected: "circle.fill"
        case .checking, .connecting, .reconnecting: "clock.arrow.circlepath"
        case .notReady: "exclamationmark.circle"
        case .unavailable: "xmark.circle"
        }
    }

    private var color: Color {
        switch state {
        case .connected: .green
        case .checking, .connecting, .reconnecting: .orange
        case .notReady: .secondary
        case .unavailable: .red
        }
    }
}
