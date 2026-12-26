// swift-tools-version: 5.10
import PackageDescription

// CryptoKit ships with Apple platforms; swift-crypto is only needed to run the tests on Linux.
#if os(Linux)
let cryptoPackages: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"),
]
let cryptoTargets: [Target.Dependency] = [.product(name: "Crypto", package: "swift-crypto")]
#else
let cryptoPackages: [Package.Dependency] = []
let cryptoTargets: [Target.Dependency] = []
#endif

let package = Package(
    name: "PurrKeepCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "PurrKeepCore", targets: ["PurrKeepCore"])],
    dependencies: cryptoPackages,
    targets: [
        .target(name: "PurrKeepCore", dependencies: cryptoTargets),
        .testTarget(name: "PurrKeepCoreTests", dependencies: ["PurrKeepCore"]),
    ]
)
