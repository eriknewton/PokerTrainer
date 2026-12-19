import Foundation

/// A play-chip reserve independent of table top-ups and the retained history limit.
public struct Bankroll: Sendable, Equatable {
    public static let startingBuyIns = 30
    public static let comfortableBuyIns = 20
    public static let startingChips = startingBuyIns * BuyIn.standard.rawValue * TableSettings.bigBlind
    public let chips: Int

    /// Whether the reserve supports this game size; these states never restrict play.
    public enum Status: Sendable, Equatable { case comfortable, thin, empty }

    public init(lifetimeNetChips: Int = 0) {
        chips = max(0, Self.startingChips + lifetimeNetChips)
    }
    public func buyIns(at buyIn: BuyIn) -> Int { chips / (buyIn.rawValue * TableSettings.bigBlind) }
    public func status(at buyIn: BuyIn) -> Status {
        if chips == 0 { return .empty }
        if buyIns(at: buyIn) < Self.comfortableBuyIns { return .thin }
        return .comfortable
    }
    public var label: String { "Bankroll \(chips.formatted(.number.grouping(.automatic))) chips" }
    public static var resetSentence: String {
        "Your bankroll starts again at \(startingChips.formatted(.number.grouping(.automatic))) chips."
    }
    public func setupSentence(at buyIn: BuyIn) -> String {
        let count = buyIns(at: buyIn)
        let summary = "\(label): \(count.formatted(.number.grouping(.automatic))) buy-ins at this size."
        switch status(at: buyIn) {
        case .comfortable: return summary
        case .thin:
            let smallerExists = BuyIn.allCases.contains { $0.rawValue < buyIn.rawValue }
            return summary + " The usual rule is \(Self.comfortableBuyIns) or more"
                + (smallerExists ? ", so a smaller buy-in fits better." : ".")
        case .empty:
            return
                "Your bankroll has run out. In a real game this is where you stop. Clearing history starts a new one."
        }
    }
}
