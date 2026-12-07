// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "BikedCore", platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "BikedCore", targets: ["BikedCore"])],
    targets: [.target(name: "BikedCore", path: "Core"), .testTarget(name: "BikedCoreTests", dependencies: ["BikedCore"], path: "Tests")])
