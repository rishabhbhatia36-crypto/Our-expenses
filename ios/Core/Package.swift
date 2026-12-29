// swift-tools-version:5.9
import PackageDescription

// The app and the widgets compile these sources directly (see project.yml).
// This package exists so the money, date and syncing rules can be tested on their own with `swift test`.
let package = Package(
    name: "ExpensesCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    targets: [
        .target(name: "ExpensesCore"),
        .testTarget(name: "ExpensesCoreTests", dependencies: ["ExpensesCore"], resources: [.copy("Fixtures")]),
    ]
)
