// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PokerCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PokerCore", targets: ["PokerCore"]),
        .library(name: "PokerUI", targets: ["PokerUI"]),
        .library(name: "PokerSolver", targets: ["PokerSolver"]),
    ],
    targets: [
        .target(name: "PokerCore"),
        .testTarget(name: "PokerCoreTests", dependencies: ["PokerCore"]),
        .target(name: "PokerUI", dependencies: ["PokerCore"]),
        .testTarget(name: "PokerUITests", dependencies: ["PokerUI"]),
        // The native endgame library, built from Solver/endgame by Solver/endgame/build-xcframework.sh.
        // The framework is not kept in git: on a fresh checkout run that script once before building.
        .binaryTarget(name: "PTEndgame", path: "Solver/PTEndgame.xcframework"),
        .target(name: "PokerSolver", dependencies: ["PokerCore", "PTEndgame"]),
        .testTarget(name: "PokerSolverTests", dependencies: ["PokerSolver", "PokerUI"]),
    ],
    swiftLanguageModes: [.v6]
)
