// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Routes", platforms: [.macOS(.v15)], targets: [
    .target(name: "Routes", resources: [.copy("Fixtures")])
])
