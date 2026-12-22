// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "RouteCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "RouteCore", targets: ["RouteCore"])],
    targets: [.target(name: "RouteCore"), .testTarget(name: "RouteCoreTests", dependencies: ["RouteCore"])]
)
