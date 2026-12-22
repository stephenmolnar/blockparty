// swift-tools-version:6.0
import PackageDescription
import Foundation

// Vault's socket client: the sibling checkout when there is one, else the public repo.
let local = FileManager.default.fileExists(atPath: Context.packageDirectory + "/../shared/Socket/Package.swift")

let package = Package(
    name: "BlockParty",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "BlockParty", targets: ["BlockParty"])],
    dependencies: [
        local ? .package(path: "../shared/Socket")
              : .package(url: "https://github.com/stephenmolnar/vault.git", from: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "BlockParty",
            dependencies: [
                .product(name: "Socket", package: local ? "Socket" : "vault"),
            ],
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
