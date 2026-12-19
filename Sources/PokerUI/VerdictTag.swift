import SwiftUI

/// Shared verdict styling for live coaching, history rows, and totals.
struct VerdictTag: View {
    let verdict: StoredVerdict
    var count: Int? = nil
    var body: some View {
        Text(count.map { "\($0) \(verdict.rawValue)" } ?? verdict.rawValue)
            .font(Theme.font(Theme.TypeScale.caption, weight: .semibold))
            .padding(.vertical, Theme.Space.tagVertical).padding(.horizontal, Theme.Space.ten)
            .foregroundStyle(verdict == .wellPlayed ? Theme.ink : Theme.secondaryText)
            .background(
                backgroundColor,
                in: Capsule()
            )
            .fixedSize()
    }
    private var backgroundColor: Color {
        switch verdict {
        case .wellPlayed: Theme.azure
        case .reasonable: Theme.surface
        case .costly: Theme.secondaryButton
        }
    }

}
