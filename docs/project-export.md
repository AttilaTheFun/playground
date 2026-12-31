# Export a Shaker project on Mac

Open a project, choose **File > Export…**, then choose a format. The list depends on the selected product and the files in the open folder. The Mac save panel asks before replacing an existing file. If the destination changes during a build, choose it again.

To try a direct build, open **Counter**, change its greeting and choose **Static website (.zip)** or **Mac disk image (.dmg)**. Check the **App source** row and select **Build and Export…**.

If the package has more than one executable, choose one in the toolbar. App exports use the product name. Android builds and generated Xcode projects give each product its own identifier based on the package and product names. A direct DMG or IPA build gets a fresh bundle identifier each time. The **Swift package (.zip)** keeps the package name and includes all products.

For **Orbit**, choose **3D model** and **Built-in Orbit courier**, or choose **Built-in Orbit soundtrack (.wav)**. To share your edits, choose **Swift package (.zip)**. Orbit’s **Static website**, **Unsigned Android app** and **Android Studio project** exports all require a website you’ve built separately.

## Choose an input

- **Source ZIP** includes the saved Swift file or the saved package’s manifests, Swift files, supported source files and assets. Save all changes first. Open the extracted folder in Shaker or Xcode. Sibling checkouts and external dependencies stay separate. Supply them to the recipient if the package requires them.
- **Single-file app** builds use the current editor text when the selected product’s entry is open. Otherwise Shaker reads the saved entry.
- **Multi-file app** builds use the saved Swift files of one self-contained executable target. For example, select **Slalom**, edit `Course.swift`, let the changes save and choose **Static website (.zip)**. Expand the file list, review it and choose **Build and Export…**. Shaker compiles the files separately in one module, preserving file-private declarations. If the manifest, file list or sources change during the build, review the changes and export again.
- **Packages** need a selected product if there are multiple executables. Shaker reads literal package declarations without executing the manifest or resolving dependencies. Multi-file builds accept up to 256 Swift files and 4 MiB total. The containing package may declare the exact bundled Shaker dependency for another product. You can add Swift files to a **New Project** app and export it directly while its declared ShakerScene dependency stays unused. For targets that use package dependencies or resources, including Reading Room and Orbit, export a **Source ZIP** and build the package with SwiftPM.
- **Previews** stay editable in source ZIPs and Xcode projects. Direct app builds and website builds use the authored `@main` entry and omit supported `#Preview` blocks, even when a preview is visible in the editor.
- **Built website folder** lets you package a site you have already built. Choose a dedicated output folder with a nonempty `index.html` at its root. Include all the resources the page needs. Shaker copies supported web assets and preserves their relative paths. Hidden files, links, SDKs, dependency caches and unsupported extensions are omitted. An unbuilt package folder is ineligible.
- **Model** accepts supported `.shaker`, `.glb` and `.stl` resources in an indexed package. Orbit also offers its built-in courier. The courier and soundtrack use the versions bundled with Shaker. Editing Orbit’s source changes the source ZIP.

For a standalone `.shaker` document, open **3D Studio** in the sidebar. Choose **Scene Actions (…) > Import Project, GLB or STL…**, select the document, then choose **File > Export Scene…**.

## Use an export

| Format | What the recipient needs |
| --- | --- |
| Static website | Unzip and serve the folder over HTTPS. Configure `.wasm` as `application/wasm`. A direct build includes the compiled app and its browser runtime. The page can make network requests if the app calls network services. |
| Mac disk image | A Mac with the same processor architecture running macOS 14 or later. Copy the app out of the disk image. The build is unsigned or ad hoc. For distribution, sign and notarize with your own developer account. |
| Unsigned iPhone app | The `.ipa` contains an arm64 device app for iOS 17 or later. Use Xcode to configure signing and provisioning before installation. The Xcode project is the editable route to a signed archive. |
| Mac or iPhone Xcode project | Available for single-file apps. Unzip and open `App.xcodeproj`. Select the App scheme, add any required dependencies and choose a bundle identifier and team. Follow `BUILDING.md`. For a multi-file app, open the exported Swift package in Xcode. |
| Unsigned Android app | Sign the `.apk` with your own tools before installing. It runs the website offline in Android System WebView on Android 8 or later. Use a current WebView. Remote services are unavailable. |
| Android Studio project | Unzip and open the directory containing `settings.gradle`. Follow `BUILDING.md` to install tools and build an APK. Choose an application ID and configure your own signing. The site is in `app/src/main/assets/site`. |
| GLB | Import one glTF binary with materials. Shaker document animations are included. Imported models are limited to Shaker’s supported geometry. |
| OBJ or STL | Both use the first frame and include parent transforms. OBJ uses metres and vertex normals. Binary STL uses millimetres. Check printability in a slicer. |
| Orbit soundtrack | A 44-second stereo WAV of the guided flight, including the six bells. The recording uses 16-bit PCM at 24 kHz. |

## Build tools and limits

- Direct Apple builds require a self-contained SwiftUI app up to 1 MiB total, the system Swift compiler and an installed SDK. Use Xcode with the iPhoneOS SDK for IPA. Apple exports remove a plain `import Isomer` line. The direct builder accepts a limited set of system imports and property wrappers in every file, including inactive blocks. Older Slalom copies with an optional `import SlalomGame` can still export websites and Android projects. For custom imports or macros, open the source package in Xcode.
- Direct APK builds require JDK 17 on the system and a trusted Android SDK with Platform 35 and Build Tools 35.0.0. Select the SDK root outside the project. Shaker runs the selected SDK’s `aapt2`, D8 and `zipalign`, plus system JDK and ZIP tools. It compiles a fixed launcher and adds the website as assets. It does not execute Gradle, website scripts or project Java on the Mac.
- ZIP exports accept up to 10,000 files and 256 MiB of uncompressed input. Folder indexing also limits the number of entries and nesting depth. Model input files are limited to 64 MiB. OBJ and STL exports accept up to 250,000 triangles.
- Export stays local. It does not launch the app, upload anything or ask for signing keys. The exporter excludes editor state, bookmarks, installed SDK files and signing profiles, and rejects recognizable credentials and machine paths. Always review your own source and assets for private data before sharing.
