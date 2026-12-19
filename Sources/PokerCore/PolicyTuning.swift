extension RuleBasedPolicy {
    enum Tuning {
        // All tuning below is a replaceable behavioral judgment, not a poker law.
        static let equityError = 0.22
        static let positionDiscount = 0.015
        static let largePreflopRaise = 8.0
        static let preflopMistakeThreshold = 0.10
        static let maximumPressure = 3.0
        static let pressurePerBlind = 0.08
        static let premiumFraction = 0.025
        static let reraiseMultiple = 3.0
        static let openingMultiple = 2.5
        static let pairBonus = 12.0
        static let pairMultiplier = 1.5
        static let lowCardWeight = 0.55
        static let suitedBonus = 2.0
        static let maximumGapPenalty = 4.0
        static let gapPenalty = 0.55
    }
}
