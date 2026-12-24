// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "QuantumNotes",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "QuantumNotesCore", targets: ["QuantumNotesCore"]),
        .executable(name: "qn", targets: ["qn"]),
        .executable(name: "QuantumNotes", targets: ["QuantumNotes"]),
    ],
    targets: [
        .target(
            name: "QuantumNotesCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "QuantumNotes",
            dependencies: ["QuantumNotesCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "qn",
            dependencies: ["QuantumNotesCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "QuantumNotesCoreTests",
            dependencies: ["QuantumNotesCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
