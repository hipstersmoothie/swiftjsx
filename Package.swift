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
    ],
    targets: [
        .target(name: "SwiftJSX", dependencies: ["SwiftJSXNodeAPI"], resources: [.copy("Resources/runtime.js"), .copy("Resources/runtime.production.js"), .copy("Resources/libraries")]),
        // Node-API on JavaScriptCore (from NativeScript/napi-ios, patched) and the
        // glue that loads NativeScript for the optional `native` backend.
        .target(name: "SwiftJSXNodeAPI", linkerSettings: [.linkedFramework("JavaScriptCore")]),
        .target(name: "SwiftJSXCompiler", resources: [
            .copy("Resources/compiler.js"), .copy("Resources/typescript.js"), .copy("Resources/checker.js"),
            .copy("Resources/guest-libs.json"), .copy("Resources/swiftjsx-types.json"),
        ]),
        .target(name: "SwiftJSXHost", dependencies: ["SwiftJSX", "SwiftJSXCompiler"]),
        .executableTarget(name: "Demo", dependencies: ["SwiftJSX"]),
        .testTarget(name: "SwiftJSXTests", dependencies: ["SwiftJSX", "SwiftJSXCompiler", "SwiftJSXHost"]),
    ],
    cxxLanguageStandard: .cxx20
)
