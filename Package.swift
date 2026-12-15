// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwiftJSX",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "SwiftJSX", targets: ["SwiftJSX"]),
        // The on-device compiler and type checker, for the host app's editor.
        .library(name: "SwiftJSXCompiler", targets: ["SwiftJSXCompiler"]),
        // Hosting mini-apps: manifests, packages, launching guests.
        .library(name: "SwiftJSXHost", targets: ["SwiftJSXHost"]),
        // The agent that builds mini-apps on the phone: provider adapters, tools, guardrails.
        .library(name: "SwiftJSXAgent", targets: ["SwiftJSXAgent"]),
        // gadg.at on AT Protocol: OAuth from the phone, spaces, publishing and installing gadgets.
        .library(name: "SwiftJSXAtproto", targets: ["SwiftJSXAtproto"]),
    ],
    dependencies: [
        // Lottie animations (`<Lottie>`): the prebuilt xcframework, so it resolves fast.
        .package(url: "https://github.com/airbnb/lottie-spm", exact: "4.6.1"),
    ],
    targets: [
        .target(name: "SwiftJSX", dependencies: ["SwiftJSXNodeAPI", .product(name: "Lottie", package: "lottie-spm")],
                // Shaders/ is compiled ahead of time into Resources/shaders (scripts/build-shaders.sh).
                exclude: ["Shaders"],
                resources: [.copy("Resources/runtime.js"), .copy("Resources/runtime.production.js"), .copy("Resources/libraries"), .copy("Resources/shaders")]),
        // Node-API on JavaScriptCore (from NativeScript/napi-ios, patched) and the
        // glue that loads NativeScript for the optional `native` backend.
        .target(name: "SwiftJSXNodeAPI", linkerSettings: [.linkedFramework("JavaScriptCore")]),
        .target(name: "SwiftJSXCompiler", resources: [
            .copy("Resources/compiler.js"), .copy("Resources/typescript.js"), .copy("Resources/checker.js"),
            .copy("Resources/guest-libs.json"), .copy("Resources/swiftjsx-types.json"),
        ]),
        .target(name: "SwiftJSXHost", dependencies: ["SwiftJSX", "SwiftJSXCompiler"], resources: [.copy("Resources/lexicons")]),
        .target(name: "SwiftJSXAgent", dependencies: ["SwiftJSX", "SwiftJSXCompiler", "SwiftJSXHost"], resources: [.copy("Resources/agent")]),
        .target(name: "SwiftJSXAtproto", dependencies: ["SwiftJSXHost"]),
        .executableTarget(name: "Demo", dependencies: ["SwiftJSX"]),
        // The agent's eval set, run on a Mac with a real model: `swift run AgentEval --help`.
        .executableTarget(name: "AgentEval", dependencies: ["SwiftJSX", "SwiftJSXHost", "SwiftJSXAgent", "SwiftJSXAtproto"]),
        .testTarget(name: "SwiftJSXTests", dependencies: ["SwiftJSX", "SwiftJSXCompiler", "SwiftJSXHost", "SwiftJSXAgent", "SwiftJSXAtproto"]),
    ],
    cxxLanguageStandard: .cxx20
)
