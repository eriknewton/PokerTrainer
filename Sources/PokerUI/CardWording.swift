import PokerCore

extension Rank {
    var spokenName: String {
        switch self {
        case .ace: "Ace"
        case .king: "King"
        case .queen: "Queen"
        case .jack: "Jack"
        case .ten: "Ten"
        case .nine: "Nine"
        case .eight: "Eight"
        case .seven: "Seven"
        case .six: "Six"
        case .five: "Five"
        case .four: "Four"
        case .three: "Three"
        case .two: "Two"
        }
    }
    var spokenPlural: String { self == .six ? "sixes" : spokenName.lowercased() + "s" }
}
extension Card {
    var spokenLabel: String { "\(rank.spokenName) of \(suit.spokenName)" }
}
extension Suit {
    var spokenName: String {
        switch self {
        case .clubs: "clubs"
        case .diamonds: "diamonds"
        case .hearts: "hearts"
        case .spades: "spades"
        }
    }
    var symbol: String {
        switch self {
        case .clubs: "♣"
        case .diamonds: "♦"
        case .hearts: "♥"
        case .spades: "♠"
        }
    }
}
