import PokerSolver
import PokerUI
import SwiftUI

/// Thin iPhone entry point; presentation and state live in the PokerUI package.
@main
struct PokerTrainerApp: App {
    var body: some Scene {
        // The Strong opponents calculate their play on the last two cards with the native library.
        WindowGroup { PokerRootView(endgame: NativeEndgameEngine()) }
    }
}
