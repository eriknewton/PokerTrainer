extension GameSession {
    func updateBreakNote() {
        // Buy-ins measure a cash game; a tournament has one entry and no buying back in.
        guard !isTournament else { return }
        if buyInsDown >= Self.breakAfterBuyInsDown && buyInsDown > highestBreakLevelShown {
            highestBreakLevelShown = buyInsDown
            breakNote =
                "You are down \(buyInsDown) buy-ins at this table. A good moment to take a break: results swing, and tired play costs more."
        }
    }
}
