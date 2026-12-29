// swift-tools-version:6.0
import PackageDescription

var products: [Product] = [
    .library(name: "MailCore", targets: ["MailCore"]),
    .executable(name: "mailctl", targets: ["mailctl"]),
    .executable(name: "mailworker", targets: ["mailworker"]),
]
var targets: [Target] = [
    .target(name: "MailCore", dependencies: [
        .product(name: "GRDB", package: "GRDB.swift"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "NIOCore", package: "swift-nio"),
        .product(name: "NIOPosix", package: "swift-nio"),
        .product(name: "NIOSSL", package: "swift-nio-ssl"),
    ]),
    .executableTarget(name: "mailctl", dependencies: ["MailCore"]),
    .executableTarget(name: "mailworker", dependencies: ["MailCore"]),
    .target(name: "MailUI", dependencies: ["MailCore"]),
    .testTarget(name: "MailCoreTests", dependencies: ["MailCore"]),
    .testTarget(name: "MailUITests", dependencies: ["MailUI", "MailCore"]),
]
#if os(macOS)
products.append(.executable(name: "MailApp", targets: ["MailApp"]))
targets.append(.executableTarget(name: "MailApp", dependencies: ["MailCore", "MailUI"]))
#endif

let package = Package(
    name: "mail-client",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.0.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "3.0.0"),
        // IMAP and SMTP: TLS with STARTTLS on Linux and macOS 14.
        .package(url: "https://github.com/apple/swift-nio", from: "2.70.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl", from: "2.27.0"),
    ],
    targets: targets
)
