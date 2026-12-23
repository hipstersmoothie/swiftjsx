import Foundation

/// The `project.pbxproj` of an exported gadget (`StandaloneExport`): an app, and a widget
/// extension when it has one. Written out here because the phone has no Xcode or XcodeGen;
/// the format is plain files and references, which every Xcode since 16 opens as is.
struct XcodeProject {
    let export: StandaloneExport
    let hasData: Bool

    /// One object: its id is made from its name, so two exports of a gadget are the same.
    private static func id(_ name: String) -> String {
        // FNV-1a, twice, for the 24 hex digits Xcode uses.
        func hash(_ seed: UInt64) -> UInt64 {
            name.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x100000001b3 }
        }
        return String(String(format: "%016lX%016lX", hash(0xcbf29ce484222325), hash(0x9e3779b97f4a7c15)).prefix(24))
    }

    private static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func list(_ items: [String]) -> String {
        "(" + items.map { "\($0), " }.joined() + ")"
    }

    private static func settings(_ values: [String: String]) -> String {
        "{ " + values.sorted { $0.key < $1.key }.map { "\(quoted($0.key)) = \(quoted($0.value)); " }.joined() + "}"
    }

    var text: String {
        let id = Self.id, list = Self.list, quoted = Self.quoted
        let name = export.projectName, hasExtension = export.hasExtension
        var objects: [String] = []
        func object(_ key: String, _ isa: String, _ fields: String) {
            objects.append("\t\t\(id(key)) = { isa = \(isa); \(fields) };")
        }

        // Files.
        struct File { var path: String; var type: String }
        var app = [File(path: "App/GadgetApp.swift", type: "sourcecode.swift")]
        if !export.app.manifest.actions.isEmpty { app.append(File(path: "App/Actions.swift", type: "sourcecode.swift")) }
        let appResources = [File(path: "App/Assets.xcassets", type: "folder.assetcatalog"),
                            File(path: "App/PrivacyInfo.xcprivacy", type: "text.xml")]
        // Folder references: what's in them is copied as it is, new files included.
        var folders = [File(path: "Gadget", type: "folder")]
        if hasData { folders.append(File(path: "MyData", type: "folder")) }
        let shared = hasExtension ? [File(path: "Shared/Intents.swift", type: "sourcecode.swift")] : []
        let widgets = hasExtension ? [File(path: "Widgets/Widgets.swift", type: "sourcecode.swift")] : []
        let widgetResources = hasExtension ? [File(path: "Widgets/PrivacyInfo.xcprivacy", type: "text.xml")] : []
        var support = [File(path: "Support/App-Info.plist", type: "text.plist.xml")]
        if export.hasAppEntitlements { support.append(File(path: "Support/App.entitlements", type: "text.plist.entitlements")) }
        if hasExtension {
            support += [File(path: "Support/Widgets-Info.plist", type: "text.plist.xml"),
                        File(path: "Support/Widgets.entitlements", type: "text.plist.entitlements")]
        }
        let top = [File(path: "README.md", type: "net.daringfireball.markdown"), File(path: "AGENTS.md", type: "net.daringfireball.markdown"),
                   File(path: "App.xcconfig", type: "text.xcconfig")]
        for file in app + appResources + folders + shared + widgets + widgetResources + support + top {
            let last = file.path.split(separator: "/").last.map(String.init) ?? file.path
            object("file \(file.path)", "PBXFileReference",
                   "lastKnownFileType = \(quoted(file.type)); name = \(quoted(last)); path = \(quoted(file.path)); sourceTree = \"<group>\";")
        }
        object("product App", "PBXFileReference", "explicitFileType = wrapper.application; includeInIndex = 0; path = \(quoted(name + ".app")); sourceTree = BUILT_PRODUCTS_DIR;")

        // Groups, in the order worth reading: the gadget first.
        func group(_ key: String, _ title: String?, _ children: [String]) {
            object("group \(key)", "PBXGroup", "children = \(list(children)); \(title.map { "name = \(quoted($0)); " } ?? "")sourceTree = \"<group>\";")
        }
        func files(_ list: [File]) -> [String] { list.map { id("file \($0.path)") } }
        group("App", "App", files(app + appResources))
        group("Support", "Support", files(support))
        group("Products", "Products", [id("product App")] + (hasExtension ? [id("product Widgets")] : []))
        var children = files(folders + top) + [id("group App")]
        if hasExtension {
            group("Widgets", "Widgets", files(widgets + widgetResources + shared))
            object("product Widgets", "PBXFileReference", "explicitFileType = \"wrapper.app-extension\"; includeInIndex = 0; path = Widgets.appex; sourceTree = BUILT_PRODUCTS_DIR;")
            children.append(id("group Widgets"))
        }
        children += [id("group Support"), id("group Products")]
        group("main", nil, children)

        // The engine.
        let package: String
        switch export.engine {
        case .local(let path):
            package = "XCLocalSwiftPackageReference"
            object("package", package, "relativePath = \(quoted(path));")
        case .revision(let sha):
            package = "XCRemoteSwiftPackageReference"
            object("package", package, "repositoryURL = \(quoted(StandaloneExport.Engine.repository)); requirement = { kind = revision; revision = \(quoted(sha)); };")
        case .branch(let branch):
            package = "XCRemoteSwiftPackageReference"
            object("package", package, "repositoryURL = \(quoted(StandaloneExport.Engine.repository)); requirement = { kind = branch; branch = \(quoted(branch)); };")
        }

        // Targets.
        func target(_ target: String, product: String, type: String, sources: [File], resources: [File], library: String,
                    settings base: [String: String], release: [String: String] = [:], phases: [String] = [], dependencies: [String] = []) {
            func buildFiles(_ files: [File]) -> [String] {
                files.map { file in
                    object("build \(target) \(file.path)", "PBXBuildFile", "fileRef = \(id("file \(file.path)"));")
                    return id("build \(target) \(file.path)")
                }
            }
            object("sources \(target)", "PBXSourcesBuildPhase", "buildActionMask = 2147483647; files = \(list(buildFiles(sources))); runOnlyForDeploymentPostprocessing = 0;")
            object("resources \(target)", "PBXResourcesBuildPhase", "buildActionMask = 2147483647; files = \(list(buildFiles(resources))); runOnlyForDeploymentPostprocessing = 0;")
            object("library \(target)", "XCSwiftPackageProductDependency",
                   (package == "XCLocalSwiftPackageReference" ? "" : "package = \(id("package")); ") + "productName = \(library);")
            object("build \(target) library", "PBXBuildFile", "productRef = \(id("library \(target)"));")
            object("frameworks \(target)", "PBXFrameworksBuildPhase", "buildActionMask = 2147483647; files = \(list([id("build \(target) library")])); runOnlyForDeploymentPostprocessing = 0;")
            configurations("target \(target)", debug: base, release: base.merging(release) { $1 }, file: nil)
            object("target \(target)", "PBXNativeTarget", """
            buildConfigurationList = \(id("configurations target \(target)")); buildPhases = \(list([id("sources \(target)"), id("frameworks \(target)"), id("resources \(target)")] + phases)); \
            buildRules = (); dependencies = \(list(dependencies)); name = \(target); packageProductDependencies = \(list([id("library \(target)")])); \
            productName = \(target); productReference = \(id("product \(target)")); productType = \(quoted(type));
            """)
        }
        func configurations(_ key: String, debug: [String: String], release: [String: String], file: String?) {
            for (name, values) in [("Debug", debug), ("Release", release)] {
                object("\(name) \(key)", "XCBuildConfiguration",
                       "\(file.map { "baseConfigurationReference = \($0); " } ?? "")buildSettings = \(Self.settings(values)); name = \(name);")
            }
            object("configurations \(key)", "XCConfigurationList",
                   "buildConfigurations = \(list([id("Debug \(key)"), id("Release \(key)")])); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;")
        }

        let orientations = "UIInterfaceOrientationPortrait"
        var appSettings = [
            "PRODUCT_NAME": name,
            // Not the name: a gadget called "Charts" would shadow Apple's module.
            "PRODUCT_MODULE_NAME": "GadgetApp",
            "PRODUCT_BUNDLE_IDENTIFIER": "$(APP_ID)",
            "INFOPLIST_FILE": "Support/App-Info.plist",
            "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
            "INFOPLIST_KEY_UISupportedInterfaceOrientations": orientations,
            "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad":
                "\(orientations) UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
        ]
        if export.hasAppEntitlements { appSettings["CODE_SIGN_ENTITLEMENTS"] = "Support/App.entitlements" }
        var phases: [String] = [], dependencies: [String] = []
        if hasExtension {
            object("embed file", "PBXBuildFile", "fileRef = \(id("product Widgets")); settings = { ATTRIBUTES = (RemoveHeadersOnCopy, ); };")
            object("embed", "PBXCopyFilesBuildPhase", "buildActionMask = 2147483647; dstPath = \"\"; dstSubfolderSpec = 13; files = \(list([id("embed file")])); name = \"Embed Foundation Extensions\"; runOnlyForDeploymentPostprocessing = 0;")
            object("proxy", "PBXContainerItemProxy", "containerPortal = \(id("project")); proxyType = 1; remoteGlobalIDString = \(id("target Widgets")); remoteInfo = Widgets;")
            object("dependency", "PBXTargetDependency", "target = \(id("target Widgets")); targetProxy = \(id("proxy"));")
            phases = [id("embed")]
            dependencies = [id("dependency")]
            target("Widgets", product: "Widgets.appex", type: "com.apple.product-type.app-extension", sources: widgets + shared, resources: widgetResources,
                   library: "SwiftJSXStandaloneWidgets", settings: [
                "PRODUCT_NAME": "Widgets",
                "PRODUCT_MODULE_NAME": "GadgetWidgetsExtension",
                "PRODUCT_BUNDLE_IDENTIFIER": "$(APP_ID).widgets",
                "INFOPLIST_FILE": "Support/Widgets-Info.plist",
                "CODE_SIGN_ENTITLEMENTS": "Support/Widgets.entitlements",
                "SKIP_INSTALL": "YES",
                "APPLICATION_EXTENSION_API_ONLY": "YES",
                "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks",
            ])
        }
        target("App", product: "\(name).app", type: "com.apple.product-type.application", sources: app + shared, resources: appResources + folders,
               library: "SwiftJSXStandalone", settings: appSettings,
               // What the person kept in the gadget is for their own phone, never for an upload.
               release: hasData ? ["EXCLUDED_SOURCE_FILE_NAMES": "MyData"] : [:], phases: phases, dependencies: dependencies)

        // The project.
        let base = [
            "SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "18.0", "TARGETED_DEVICE_FAMILY": "1,2",
            "SWIFT_VERSION": "6.0", "CODE_SIGN_STYLE": "Automatic", "GENERATE_INFOPLIST_FILE": "YES",
            "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        ]
        configurations("project", debug: base.merging([
            "ONLY_ACTIVE_ARCH": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
            "ENABLE_TESTABILITY": "YES", "DEBUG_INFORMATION_FORMAT": "dwarf",
        ]) { $1 }, release: base.merging([
            "SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "VALIDATE_PRODUCT": "YES",
        ]) { $1 }, file: id("file App.xcconfig"))
        object("project", "PBXProject", """
        attributes = { BuildIndependentTargetsInParallel = 1; LastUpgradeCheck = 2600; }; buildConfigurationList = \(id("configurations project")); \
        compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = \(id("group main")); \
        packageReferences = \(list([id("package")])); productRefGroup = \(id("group Products")); projectDirPath = ""; projectRoot = ""; \
        targets = \(list([id("target App")] + (hasExtension ? [id("target Widgets")] : [])));
        """)

        return """
        // !$*UTF8*$!
        {
        \tarchiveVersion = 1;
        \tclasses = {};
        \tobjectVersion = 60;
        \tobjects = {
        \(objects.joined(separator: "\n"))
        \t};
        \trootObject = \(id("project"));
        }

        """
    }

    /// The Run button's scheme, so Xcode starts on the app and not on the widget extension.
    static func scheme(name: String) -> String {
        let app = """
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="\(id("target App"))" BuildableName="\(name).app" BlueprintName="App" ReferencedContainer="container:\(name).xcodeproj"/>
        """
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme LastUpgradeVersion="2600" version="1.7">
          <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
            <BuildActionEntries>
              <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
                \(app)
              </BuildActionEntry>
            </BuildActionEntries>
          </BuildAction>
          <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
            <BuildableProductRunnable runnableDebuggingMode="0">
              \(app)
            </BuildableProductRunnable>
          </LaunchAction>
          <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
            <BuildableProductRunnable runnableDebuggingMode="0">
              \(app)
            </BuildableProductRunnable>
          </ProfileAction>
          <AnalyzeAction buildConfiguration="Debug"/>
          <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
        </Scheme>

        """
    }
}
