import Foundation

/// Editable platform projects from an explicit app source or an already
/// built website. Assembly does no filesystem access or code execution.
public enum ProjectNative {
    public enum Failure: LocalizedError, Equatable {
        case invalidName, unsupportedPlatform, missingApp, missingIndex, invalidAsset

        public var errorDescription: String? {
            switch self {
            case .invalidName: "Choose a short app name without path separators, quotes or a leading dot."
            case .unsupportedPlatform: "Choose an iOS or macOS project."
            case .missingApp: "Choose a single SwiftUI app file with an @main entry point."
            case .missingIndex: "The website needs an index.html file at its root."
            case .invalidAsset: "The website contains an unsafe or conflicting file path."
            }
        }
    }

    private struct Title {
        let text: String
        let identifier: String
        var xml: String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }

        init(_ name: String, productID: UInt64?) throws {
            let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, value.utf8.count <= 120, value.utf8.first != 46,
                  value.rangeOfCharacter(from: .controlCharacters) == nil,
                  !value.unicodeScalars.contains(where: { $0.value == 0xfffe || $0.value == 0xffff }),
                  !value.utf8.contains(where: { "/\\:\"$".utf8.contains($0) })
            else { throw Failure.invalidName }
            text = value
            if let productID {
                identifier = "org.example.shaker.appm" + String(productID, radix: 16)
                return
            }
            let slug = value.lowercased().utf8.filter { (97...122).contains($0) || (48...57).contains($0) }
            let suffix = slug.isEmpty ? value.utf8.prefix(12).map { String($0, radix: 16) }.joined()
                : String(decoding: slug.prefix(48), as: UTF8.self)
            identifier = "org.example.shaker.app" + suffix
        }
    }

    /// The caller supplies an independent SwiftUI App. Xcode treats a file
    /// named main.swift as top-level code, so keep @main in App.swift.
    public static func apple(source: String, name: String, platform: String,
                             productID: UInt64? = nil) throws -> [String: Data] {
        let title = try Title(name, productID: productID)
        guard source.contains("@main"), !source.utf8.contains(0) else { throw Failure.missingApp }
        let destination: String
        let settings: String
        switch platform {
        case "ios":
            destination = "an iPhone or iPad simulator"
            settings = """
            SDKROOT = iphoneos;
            IPHONEOS_DEPLOYMENT_TARGET = 17.0;
            TARGETED_DEVICE_FAMILY = "1,2";
            SUPPORTS_MACCATALYST = NO;
            INFOPLIST_KEY_UILaunchScreen_Generation = YES;
            INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
            """
        case "macos":
            destination = "My Mac"
            settings = """
            SDKROOT = macosx;
            MACOSX_DEPLOYMENT_TARGET = 14.0;
            INFOPLIST_KEY_NSPrincipalClass = NSApplication;
            """
        default: throw Failure.unsupportedPlatform
        }

        let targetSettings = """
        \(settings)
        GENERATE_INFOPLIST_FILE = YES;
        INFOPLIST_KEY_CFBundleDisplayName = "\(title.text)";
        PRODUCT_NAME = "\(title.text)";
        PRODUCT_BUNDLE_IDENTIFIER = \(title.identifier);
        PRODUCT_MODULE_NAME = ExportedApp;
        CURRENT_PROJECT_VERSION = 1;
        MARKETING_VERSION = 1.0;
        SWIFT_VERSION = 5.0;
        """
        let project = """
        // !$*UTF8*$!
        {
            archiveVersion = 1;
            classes = {};
            objectVersion = 56;
            objects = {
                A00000000000000000000001 = {
                    isa = PBXProject;
                    buildConfigurationList = A0000000000000000000000B;
                    compatibilityVersion = "Xcode 14.0";
                    developmentRegion = en;
                    hasScannedForEncodings = 0;
                    knownRegions = (en, Base);
                    mainGroup = A00000000000000000000003;
                    productRefGroup = A00000000000000000000005;
                    projectDirPath = "";
                    projectRoot = "";
                    targets = (A00000000000000000000002);
                };
                A00000000000000000000002 = {
                    isa = PBXNativeTarget;
                    buildConfigurationList = A0000000000000000000000C;
                    buildPhases = (A00000000000000000000009, A0000000000000000000000A);
                    buildRules = ();
                    dependencies = ();
                    name = App;
                    productName = "\(title.text)";
                    productReference = A00000000000000000000007;
                    productType = "com.apple.product-type.application";
                };
                A00000000000000000000003 = {
                    isa = PBXGroup;
                    children = (A00000000000000000000004, A00000000000000000000005);
                    sourceTree = "<group>";
                };
                A00000000000000000000004 = {
                    isa = PBXGroup; path = App; sourceTree = "<group>";
                    children = (A00000000000000000000006);
                };
                A00000000000000000000005 = {
                    isa = PBXGroup; name = Products; sourceTree = "<group>";
                    children = (A00000000000000000000007);
                };
                A00000000000000000000006 = {
                    isa = PBXFileReference; lastKnownFileType = sourcecode.swift;
                    path = App.swift; sourceTree = "<group>";
                };
                A00000000000000000000007 = {
                    isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0;
                    path = "\(title.text).app"; sourceTree = BUILT_PRODUCTS_DIR;
                };
                A00000000000000000000008 = {
                    isa = PBXBuildFile; fileRef = A00000000000000000000006;
                };
                A00000000000000000000009 = {
                    isa = PBXSourcesBuildPhase; buildActionMask = 2147483647;
                    files = (A00000000000000000000008); runOnlyForDeploymentPostprocessing = 0;
                };
                A0000000000000000000000A = {
                    isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647;
                    files = (); runOnlyForDeploymentPostprocessing = 0;
                };
                A0000000000000000000000B = {
                    isa = XCConfigurationList; buildConfigurations = (A0000000000000000000000D, A0000000000000000000000E);
                    defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;
                };
                A0000000000000000000000C = {
                    isa = XCConfigurationList; buildConfigurations = (A0000000000000000000000F, A00000000000000000000010);
                    defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;
                };
                A0000000000000000000000D = {
                    isa = XCBuildConfiguration; name = Debug;
                    buildSettings = { SWIFT_OPTIMIZATION_LEVEL = "-Onone"; SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG; };
                };
                A0000000000000000000000E = {
                    isa = XCBuildConfiguration; name = Release;
                    buildSettings = { SWIFT_OPTIMIZATION_LEVEL = "-O"; };
                };
                A0000000000000000000000F = {
                    isa = XCBuildConfiguration; name = Debug;
                    buildSettings = { \(targetSettings) };
                };
                A00000000000000000000010 = {
                    isa = XCBuildConfiguration; name = Release;
                    buildSettings = { \(targetSettings) };
                };
            };
            rootObject = A00000000000000000000001;
        }

        """
        let reference = """
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="A00000000000000000000002"
            BuildableName="\(title.xml).app" BlueprintName="App" ReferencedContainer="container:App.xcodeproj"/>
        """
        let scheme = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Scheme version="1.7">
            <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
                <BuildActionEntries>
                    <BuildActionEntry buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES"
                                      buildForTesting="YES" buildForAnalyzing="YES">
                        \(reference)
                    </BuildActionEntry>
                </BuildActionEntries>
            </BuildAction>
            <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB"
                          selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0">
                <BuildableProductRunnable runnableDebuggingMode="0">\(reference)</BuildableProductRunnable>
            </LaunchAction>
            <ProfileAction buildConfiguration="Release">
                <BuildableProductRunnable runnableDebuggingMode="0">\(reference)</BuildableProductRunnable>
            </ProfileAction>
            <AnalyzeAction buildConfiguration="Debug"/>
            <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
        </Scheme>

        """
        let instructions = """
        # Run in Xcode

        Open App.xcodeproj, select the App scheme and \(destination), then choose Product > Run.
        Edit App/App.swift to change the app. The project uses Apple's SwiftUI and system frameworks.
        For distribution, choose your own bundle identifier and development team in Signing & Capabilities.

        """
        return [
            "App/App.swift": Data(source.utf8),
            "App.xcodeproj/project.pbxproj": Data(project.utf8),
            "App.xcodeproj/xcshareddata/xcschemes/App.xcscheme": Data(scheme.utf8),
            "BUILDING.md": Data(instructions.utf8),
        ]
    }

    /// The Swift app has already been compiled to WebAssembly by the site
    /// exporter. Only the small Activity hosting Android's WebView is Java.
    public static func android(site: [String: Data], name: String, productID: UInt64? = nil) throws -> [String: Data] {
        let title = try Title(name, productID: productID)
        guard site["index.html"]?.isEmpty == false else { throw Failure.missingIndex }
        let settings = """
        pluginManagement {
            repositories {
                google()
                mavenCentral()
                gradlePluginPortal()
            }
        }
        rootProject.name = 'App'
        include ':app'

        """
        let build = """
        plugins {
            id 'com.android.application' version '8.7.0'
        }

        android {
            namespace 'dev.shaker.exported'
            compileSdk 35
            defaultConfig {
                applicationId '\(title.identifier)'
                minSdk 26
                targetSdk 35
                versionCode 1
                versionName '1.0'
            }
        }

        """
        let manifest = """
        <?xml version="1.0" encoding="utf-8"?>
        <manifest xmlns:android="http://schemas.android.com/apk/res/android">
            <application android:label="@string/app_name" android:allowBackup="false"
                         android:theme="@android:style/Theme.Material.Light.NoActionBar"
                         android:usesCleartextTraffic="false">
                <activity android:name="dev.shaker.exported.MainActivity" android:exported="true"
                          android:configChanges="orientation|screenSize|smallestScreenSize|keyboardHidden">
                    <intent-filter>
                        <action android:name="android.intent.action.MAIN"/>
                        <category android:name="android.intent.category.LAUNCHER"/>
                    </intent-filter>
                </activity>
            </application>
        </manifest>

        """
        let strings = """
        <?xml version="1.0" encoding="utf-8"?>
        <resources>
            <string name="app_name" formatted="false">"\(title.xml)"</string>
        </resources>

        """
        let instructions = """
        # Run in Android Studio

        Open the folder containing settings.gradle. Use JDK 17, Android SDK 35,
        Gradle 8.9 and Android Gradle Plugin 8.7.0. Select the app module and Run
        on a device or emulator with a current Android System WebView.

        The Java activity hosts the app in Android's WebView. The Swift app is
        compiled into the website in app/src/main/assets/site. Replace that
        folder with a new site export to update the app. All assets ship in
        the APK and the app requests no network permission.

        With the build tools and plugin cached locally, run
        `gradle --offline :app:assembleRelease` from this folder. The unsigned APK
        is written to app/build/outputs/apk/release/app-release-unsigned.apk.
        Choose a unique applicationId and sign the release before installing or distributing it.

        """
        var project = [
            "settings.gradle": Data(settings.utf8),
            "app/build.gradle": Data(build.utf8),
            "app/src/main/AndroidManifest.xml": Data(manifest.utf8),
            "app/src/main/res/values/strings.xml": Data(strings.utf8),
            "app/src/main/java/dev/shaker/exported/MainActivity.java": Data(activity.utf8),
            "BUILDING.md": Data(instructions.utf8),
        ]
        // A case-insensitive checkout must still yield each byte at its
        // exact URL. Reject file/directory conflicts in either input order.
        var entries: [String: String] = [:]
        for (path, data) in site {
            guard path.utf8.count <= 1024, path.rangeOfCharacter(from: .controlCharacters) == nil,
                  !path.utf8.contains(where: { "\\:%?#\"*<>|".utf8.contains($0) })
            else { throw Failure.invalidAsset }
            let parts = path.utf8.split(separator: 47, omittingEmptySubsequences: false)
            var parent = ""
            for (i, part) in parts.enumerated() {
                guard !part.isEmpty, part.count <= 255, part.first != 46, part.last != 46, part.last != 32
                else { throw Failure.invalidAsset }
                let current = parent + String(decoding: part, as: UTF8.self)
                let key = current.lowercased()
                let spelling = i == parts.count - 1 ? current : current + "/"
                if let prior = entries[key], !prior.utf8.elementsEqual(spelling.utf8) {
                    throw Failure.invalidAsset
                }
                entries[key] = spelling
                parent = spelling
            }
            project["app/src/main/assets/site/" + path] = data
        }
        return project
    }

    private static let activity = #"""
    package dev.shaker.exported;

    import android.app.Activity;
    import android.net.Uri;
    import android.os.Bundle;
    import android.webkit.MimeTypeMap;
    import android.webkit.WebResourceRequest;
    import android.webkit.WebResourceResponse;
    import android.webkit.WebSettings;
    import android.webkit.WebView;
    import android.webkit.WebViewClient;
    import android.widget.FrameLayout;
    import java.io.ByteArrayInputStream;
    import java.io.IOException;
    import java.io.InputStream;
    import java.util.Collections;
    import java.util.Locale;

    public final class MainActivity extends Activity {
        private static final String HOST = "appassets.androidplatform.net";
        private WebView web;

        @Override protected void onCreate(Bundle state) {
            super.onCreate(state);
            FrameLayout root = new FrameLayout(this);
            root.setFitsSystemWindows(true);
            web = new WebView(this);
            WebSettings settings = web.getSettings();
            settings.setJavaScriptEnabled(true);
            settings.setDomStorageEnabled(true);
            settings.setAllowFileAccess(false);
            settings.setAllowContentAccess(false);
            settings.setBlockNetworkLoads(true);
            web.setWebViewClient(new LocalSite());
            root.addView(web);
            setContentView(root);
            web.loadUrl("https://" + HOST + "/index.html");
        }

        @Override protected void onPause() {
            web.onPause();
            super.onPause();
        }

        @Override protected void onResume() {
            super.onResume();
            web.onResume();
        }

        @Override protected void onDestroy() {
            ((FrameLayout) web.getParent()).removeView(web);
            web.destroy();
            super.onDestroy();
        }

        private static String localPath(WebResourceRequest request) {
            Uri url = request.getUrl();
            if (!"GET".equals(request.getMethod()) || !"https".equals(url.getScheme())
                    || !HOST.equals(url.getEncodedAuthority())) return null;
            String path = url.getPath();
            if (path == null || !path.startsWith("/") || path.contains("\\")
                    || path.contains("%") || path.indexOf(0) >= 0) return null;
            if (path.endsWith("/")) path += "index.html";
            String name = path.substring(1);
            for (String part : name.split("/")) {
                if (part.isEmpty() || part.startsWith(".")) return null;
            }
            return name;
        }

        private static String type(String path) {
            String ext = path.substring(path.lastIndexOf('.') + 1).toLowerCase(Locale.ROOT);
            switch (ext) {
                case "js": case "mjs": return "text/javascript";
                case "wasm": return "application/wasm";
                case "json": return "application/json";
                case "html": case "htm": return "text/html";
                case "css": return "text/css";
                default:
                    String mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext);
                    return mime == null ? "application/octet-stream" : mime;
            }
        }

        private final class LocalSite extends WebViewClient {
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return localPath(request) == null;
            }

            @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                String path = localPath(request);
                if (path != null) {
                    try {
                        InputStream stream = getAssets().open("site/" + path);
                        String mime = type(path);
                        return new WebResourceResponse(mime, mime.startsWith("text/") ? "UTF-8" : null,
                                200, "OK", Collections.singletonMap("Cache-Control", "no-store"), stream);
                    } catch (IOException missing) {
                        // Missing assets and refused requests have no network fallback.
                    }
                }
                return new WebResourceResponse("text/plain", "UTF-8", 404, "Not Found",
                        Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
            }
        }
    }

    """#
}
