// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MoneyJar",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "MoneyJarPhone", targets: ["MoneyJarPhone"])],
    targets: [
        .target(name: "MoneyJarCore"),
        .target(name: "MoneyJarUI", dependencies: ["MoneyJarCore"]),
        .executableTarget(name: "MoneyJar", dependencies: ["MoneyJarCore", "MoneyJarUI"]),
        // The iPhone app. It also builds on a Mac, so its screens and syncing can be checked without Xcode.
        .target(name: "MoneyJarPhone", dependencies: ["MoneyJarCore", "MoneyJarUI"]),
        .executableTarget(name: "PhoneCheck", dependencies: ["MoneyJarPhone"]),
        // Lets the Android app's tests sync with this code. See scripts/check-android.sh.
        .executableTarget(name: "MacCheck", dependencies: ["MoneyJarCore"]),
        .testTarget(name: "MoneyJarCoreTests", dependencies: ["MoneyJarCore"]),
    ]
)
