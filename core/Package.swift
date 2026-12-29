// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CalorieCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "CalorieCore", targets: ["CalorieCore"]),
        .executable(name: "calorieEval", targets: ["CalorieEval"]),
    ],
    targets: [
        .target(name: "CalorieCore", resources: [.copy("Resources/foods.json")]),
        .executableTarget(name: "CalorieEval", dependencies: ["CalorieCore"]),
        .testTarget(name: "CalorieCoreTests", dependencies: ["CalorieCore"]),
    ]
)
