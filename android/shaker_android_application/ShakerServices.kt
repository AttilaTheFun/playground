// Shaker's host on Android, installed through the generated
// bindings before the runtime starts: the ShakerHostService (compile,
// run) and the app-authored host view the shared screens draw, the run
// surface (the code editor is SwiftUI's TextEditor since isomer 0.69, which
// draws the app's monospaced font on Android). The shell takes no platform
// services (its network and files are Isomer's Foundation).
//
// Compiling: swift-frontend and wasm-ld built for Android (stage_toolchain.sh),
// run as processes from the APK's native library directory against the SDK
// unpacked from the app's assets on first use.
// Running: the build (a `iso_hot` reactor, as on the web and iOS) in
// RunActivity, a window and process of its own; the run cover here only
// waits for it to close.

package dev.isomer.runtime

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import dev.isomer.platform.PlatformServicesWasm
import java.io.File
import java.net.URL
import java.util.zip.ZipInputStream
import kotlin.concurrent.thread
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.suspendCoroutine
import org.json.JSONObject

object ShakerAndroidServices {
    /** [activity]: the installer runs before the runtime attaches, so the
     *  context comes from the activity, not HostServices. */
    fun install(activity: androidx.activity.ComponentActivity) {
        val context = activity.applicationContext
        // Remove only the pre-0.38 key. The runtime owns the namespaced
        // renderer preference for the next process launch.
        context.getSharedPreferences("isomer", Context.MODE_PRIVATE).edit().remove("renderer").apply()
        val preferences = context.getSharedPreferences("shaker", Context.MODE_PRIVATE)
        // Runs now keep their logins under one namespace per project id. The
        // old shared "shaker_run" store, keyed by no project, can't be
        // moved to one, so delete it once. Crash-safe: the mark is set only
        // after the clear commits, and clearing an already-empty store is a
        // no-op, so a second launch deletes nothing more.
        if (!preferences.getBoolean("cleared_shared_run_logins", false)) {
            val cleared = context.getSharedPreferences("iso-keychain-shaker_run", Context.MODE_PRIVATE)
                .edit().clear().commit()
            if (cleared) preferences.edit().putBoolean("cleared_shared_run_logins", true).commit()
        }
        val host = AndroidShakerHost(context)
        SwiftUIBridge.installShakerHost(host = host)
        SwiftUIBridge.installAndroidProjects(host = AndroidDocuments(activity, host))
        ShakerRun.listen(context)
        AppHostViews.factories["surface"] = { _, modifier, edit -> RunSurfaceView(modifier, edit) }
    }
}


/** The compiler (native executables in the APK's library directory) and the
 *  SDK, unpacked from assets/toolchain.zip on first use (or after a newer zip
 *  ships: the manifest's version names the unpacking), with this build's own
 *  Isomer SDK (assets/sdk.zip) unpacked over the one the toolchain was
 *  staged with (again after each install of the app). */
private class Toolchain(private val context: Context) {
    val root = File(context.filesDir, "toolchain")
    private val libraries = File(context.applicationInfo.nativeLibraryDir)
    val frontend get() = File(libraries, "libswift-frontend.so")
    val linker get() = File(libraries, "libwasm-ld.so")
    val libraryPath: String get() = libraries.absolutePath
    /** Macros, as the iOS Shaker's compiler runs them: the in-process
     *  plugin server and the prebuilt plugins (ObservationMacros for
     *  @Observable, SwiftMacros for @TaskLocal and the like), loaded by the
     *  frontend with dlopen. Empty when the toolchain was staged without them. */
    val macroArguments: List<String> get() {
        val server = File(libraries, "libSwiftInProcPluginServer.so")
        if (!server.exists()) return emptyList()
        return listOf("-in-process-plugin-server-path", server.absolutePath) +
            listOf("libObservationMacros.so", "libSwiftMacros.so").map { File(libraries, it) }.filter { it.exists() }
                .flatMap { listOf("-load-plugin-library", it.absolutePath) }
    }
    private val marker get() = File(root, ".unpacked")

    val packaged: Boolean get() = frontend.exists() && linker.exists() &&
        try { context.assets.open("toolchain.zip").close(); true } catch (_: Exception) { false }

    /** null when ready, else why not. */
    @Synchronized fun ensure(): String? {
        if (!packaged) return "the toolchain is not in this build (run stage_toolchain.sh, then build again)"
        val toolchainVersion = try {
            ZipInputStream(context.assets.open("toolchain.zip")).use { zip ->
                generateSequence { zip.nextEntry }.firstOrNull { it.name == "manifest.json" }
                    ?.let { JSONObject(zip.readBytes().toString(Charsets.UTF_8)).optString("version") }
            } ?: "unversioned"
        } catch (e: Exception) { return "cannot read the toolchain: $e" }
        // An app updated in place may carry a new SDK with the same
        // toolchain: its install names the unpacking too.
        val installed = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
        val packagedVersion = "$toolchainVersion/$installed"
        if (marker.exists() && marker.readText() == packagedVersion) return null
        root.deleteRecursively()
        root.mkdirs()
        try {
            unpack("toolchain.zip", root)
            if (hasAsset("sdk.zip")) {
                val sdk = File(root, "sdk")
                sdk.deleteRecursively()
                unpack("sdk.zip", sdk)
            }
        } catch (e: Exception) { return "cannot unpack the toolchain: $e" }
        marker.writeText(packagedVersion)
        return null
    }

    private fun hasAsset(name: String): Boolean =
        try { context.assets.open(name).close(); true } catch (_: Exception) { false }

    private fun unpack(asset: String, into: File) {
        into.mkdirs()
        ZipInputStream(context.assets.open(asset)).use { zip ->
            var entry = zip.nextEntry
            while (entry != null) {
                val target = File(into, entry.name)
                if (!target.canonicalPath.startsWith(into.canonicalPath)) throw IllegalStateException("bad path ${entry.name}")
                if (entry.isDirectory) target.mkdirs() else {
                    target.parentFile?.mkdirs()
                    target.outputStream().use { zip.copyTo(it) }
                }
                entry = zip.nextEntry
            }
        }
    }

    /** The SDK's layout: the toolchain's manifest (the browser bundle's), its
     *  `sdk` section taken from the SDK's own manifest when this build's SDK
     *  was unpacked over the staged one. */
    val manifest: JSONObject get() {
        val toolchain = JSONObject(File(root, "manifest.json").readText())
        val own = File(root, "sdk/manifest.json")
        if (!own.exists()) return toolchain
        val sdkManifest = JSONObject(own.readText())
        val sdk = toolchain.getJSONObject("sdk")
        sdk.put("modules", "sdk/modules")
        val archives = org.json.JSONArray()
        val ownArchives = sdkManifest.getJSONArray("archives")
        for (i in 0 until ownArchives.length()) archives.put("sdk/" + ownArchives.getString(i))
        sdk.put("archives", archives)
        val clangModules = org.json.JSONArray()
        val ownModules = sdkManifest.optJSONArray("clang_modules") ?: org.json.JSONArray()
        for (i in 0 until ownModules.length()) {
            val module = ownModules.getJSONObject(i)
            clangModules.put(JSONObject().apply {
                module.optString("modulemap").takeIf { it.isNotEmpty() }?.let { put("modulemap", "sdk/$it") }
                module.optString("include").takeIf { it.isNotEmpty() }?.let { put("include", "sdk/$it") }
            })
        }
        sdk.put("clangModules", clangModules)
        sdkManifest.opt("exports")?.let { sdk.put("exports", it) }
        return toolchain
    }
}

/** Whether the build's window (RunActivity, its own process) is up. */
object ShakerRun {
    var running by mutableStateOf(false)

    fun listen(context: Context) {
        val receiver = object : android.content.BroadcastReceiver() {
            override fun onReceive(c: Context?, intent: android.content.Intent?) { running = false }
        }
        val filter = android.content.IntentFilter(RunActivity.ACTION_STOPPED)
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag") context.registerReceiver(receiver, filter)
        }
    }
}

class AndroidShakerHost(private val context: Context) : ShakerHostService {
    private val toolchain = Toolchain(context)
    private val webSite = WebRunSite(context)
    private val work = File(context.filesDir, "work")
    @Volatile private var status: String = if (toolchain.packaged) "Swift toolchain on the phone (swift-frontend for Android)" else "No compiler: " + (toolchain.ensure() ?: "")
    @Volatile private var lastBuild: File? = null

    override suspend fun compile(source: String): String = compileInputs { listOf(source) }

    // Project builds share the Swift argument builder with the native
    // editors. This private editor bridge owns only the APK tools and their
    // Android process environment. Guests never receive it.
    suspend fun compilerSetup(): String = offMain {
        toolchain.ensure()?.let { throw IllegalStateException(it) }
        work.mkdirs()
        val sdk = toolchain.manifest.getJSONObject("sdk")
        val macros = toolchain.macroArguments
        JSONObject().apply {
            put("work", work.absolutePath)
            put("sdk", File(toolchain.root, "sdk").absolutePath)
            put("sysroot", File(toolchain.root, sdk.getString("sysroot")).absolutePath)
            put("resourceDir", File(toolchain.root, sdk.getString("resourceDir")).absolutePath)
            if (macros.isNotEmpty()) put("server", macros[1])
            put("plugins", org.json.JSONArray(macros.drop(2).chunked(2).map { it[1] }))
        }.toString()
    }

    private fun packageDirectory(id: String): File {
        require(java.util.UUID.fromString(id).toString().equals(id, ignoreCase = true))
        return File(work, "package-$id")
    }

    suspend fun compilerStep(id: String, link: Boolean, arguments: String): String = offMain {
        val directory = packageDirectory(id)
        val values = org.json.JSONArray(arguments)
        val args = List(values.length()) { values.getString(it) }
        val prefix = if (link) listOf("wasm-ld", "-flavor", "wasm") else listOf("swift-frontend")
        val env = mapOf("HOME" to directory.absolutePath, "TMPDIR" to directory.absolutePath)
        val result = run(if (link) toolchain.linker else toolchain.frontend, prefix + args, env, directory)
        if (result.ok) "" else result.output.replace(directory.absolutePath + "/", "").ifBlank {
            "The compiler stopped with code " + result.exitCode
        }
    }

    fun publishApplication(id: String) {
        val built = File(packageDirectory(id), "UserApp.wasm")
        val installed = File(work, "UserApp.wasm")
        android.system.Os.rename(built.absolutePath, installed.absolutePath)
        lastBuild = installed
    }

    private suspend fun compileInputs(read: () -> List<String>): String = offMain { compileNow(read()) }

    private suspend fun offMain(body: () -> String): String = suspendCoroutine { cont ->
        thread(name = "shaker-compile") {
            try { cont.resume(body()) } catch (e: Throwable) { cont.resumeWithException(e) }
        }
    }

    private fun compileNow(sources: List<String>): String {
        toolchain.ensure()?.let { status = "No compiler: $it"; return it }
        val manifest = toolchain.manifest.getJSONObject("sdk")
        val T = { path: String -> File(toolchain.root, path).absolutePath }
        work.mkdirs()
        // Staged names match BrowserProgram's diagnostic map. No project
        // path, manifest text or compiler option comes from the archive.
        val inputs = sources.mapIndexed { index, source ->
            val path = if (sources.size == 1) "App.swift" else "File$index.swift"
            File(work, path).apply { writeText(source) }.absolutePath
        }
        val obj = File(work, "UserApp.o"); obj.delete()
        val wasm = File(work, "UserApp.link.wasm"); wasm.delete()
        File(work, "module-cache").mkdirs()
        val env = mapOf("HOME" to work.absolutePath, "TMPDIR" to work.absolutePath)
        // 1. swift-frontend -frontend -c … (the flags the web driver uses).
        val frontendArgs = mutableListOf(
            "swift-frontend", "-frontend", "-c", *inputs.toTypedArray(),
            "-target", "wasm32-unknown-wasip1", "-Xcc", "--target=wasm32-unknown-wasip1",
            "-disable-objc-interop", "-use-static-resource-dir", "-sdk", T(manifest.getString("sysroot")),
            "-resource-dir", T(manifest.getString("resourceDir")), "-I", T(manifest.getString("modules")),
            "-module-cache-path", File(work, "module-cache").absolutePath,
            "-swift-version", "5", "-Onone", "-parse-as-library", "-module-name", "UserApp", "-o", obj.absolutePath,
        )
        frontendArgs += toolchain.macroArguments
        val clangModules = manifest.optJSONArray("clangModules")
        for (i in 0 until (clangModules?.length() ?: 0)) {
            val entry = clangModules!!.getJSONObject(i)
            entry.optString("modulemap").takeIf { it.isNotEmpty() }?.let { frontendArgs += listOf("-Xcc", "-fmodule-map-file=" + T(it)) }
            entry.optString("include").takeIf { it.isNotEmpty() }?.let { frontendArgs += listOf("-Xcc", "-I", "-Xcc", T(it)) }
        }
        val frontendStarted = android.os.SystemClock.uptimeMillis()
        val compiled = run(toolchain.frontend, frontendArgs, env)
        android.util.Log.i("Shaker", "[build] swift-frontend: ${android.os.SystemClock.uptimeMillis() - frontendStarted}ms")
        if (!compiled.ok || !obj.exists()) {
            return compiled.output.replace(work.absolutePath + "/", "").ifBlank { "swift-frontend exited with ${compiled.exitCode}" }
        }
        // 2. wasm-ld: the reactor link.
        // lld picks its flavor from argv[0]; the executable is named
        // libwasm-ld.so, so the flavor is said outright.
        val linkArgs = mutableListOf(
            "wasm-ld", "-flavor", "wasm", "-m", "wasm32", "-L" + T(manifest.getString("resourceDir")) + "/wasi",
            "-L" + T(manifest.getString("sysroot")) + "/lib/wasm32-wasip1",
            T(manifest.getString("sysroot")) + "/lib/wasm32-wasip1/crt1-reactor.o", "--entry", "_initialize",
            obj.absolutePath, "--whole-archive",
        )
        val archives = manifest.getJSONArray("archives")
        for (i in 0 until archives.length()) linkArgs += T(archives.getString(i))
        linkArgs += "--no-whole-archive"
        // The hosts' entries exported and the rest dead-stripped, as isomer
        // ships its reactors (Foundation would otherwise be all there);
        // an SDK without the list exports everything.
        val exports = manifest.optJSONArray("exports")
        if (exports != null) {
            linkArgs += "--gc-sections"
            for (i in 0 until exports.length()) linkArgs += "--export-if-defined=" + exports.getString(i)
        } else {
            linkArgs += listOf("--export-all", "--no-gc-sections")
        }
        linkArgs += listOf(
            "-z", "stack-size=16777216",
            T(manifest.getString("resourceDir")) + "/wasi/wasm32/swiftrt.o",
            "-lswiftCore", "-lswiftSwiftOnoneSupport", "-lswiftWASILibc", "-lswift_Concurrency", "-lswift_RegexParser", "-lswift_StringProcessing",
            "-lswiftObservation", "-lswiftSynchronization",
            "-lc++", "-lc++abi", "-ldl", "-lm", "-lwasi-emulated-mman", "-lwasi-emulated-signal", "-lwasi-emulated-process-clocks", "-lwasi-emulated-getpid",
            "--global-base=4096", "--table-base=4096", "-lc", T(manifest.getString("resourceDir")) + "/clang/lib/wasip1/libclang_rt.builtins-wasm32.a",
            "-o", wasm.absolutePath,
        )
        val linkStarted = android.os.SystemClock.uptimeMillis()
        val linked = run(toolchain.linker, linkArgs, mapOf("HOME" to work.absolutePath))
        android.util.Log.i("Shaker", "[build] wasm-ld: ${android.os.SystemClock.uptimeMillis() - linkStarted}ms")
        if (!linked.ok || !wasm.exists()) {
            return linked.output.replace(work.absolutePath + "/", "").ifBlank { "wasm-ld exited with ${linked.exitCode}" }
        }
        // (The run's own window runs the module as it is, under Isomer's
        // wasm engine on Android, WasmKit's interpreter: nothing more to make
        // here.)
        val installed = File(work, "UserApp.wasm")
        android.system.Os.rename(wasm.absolutePath, installed.absolutePath)
        lastBuild = installed
        return ""
    }

    private class Outcome(val exitCode: Int, val output: String) { val ok get() = exitCode == 0 }

    /** Runs a toolchain executable with its libraries beside it; argv[0] is
     *  the program's name (what the frontend reads its own path from). */
    private fun run(executable: File, argv: List<String>, env: Map<String, String>, directory: File = work): Outcome {
        val process = ProcessBuilder(listOf(executable.absolutePath) + argv.drop(1))
            .directory(directory)
            .redirectErrorStream(true)
            .apply { environment().putAll(env); environment()["LD_LIBRARY_PATH"] = toolchain.libraryPath }
            .start()
        val output = process.inputStream.bufferedReader().readText()
        return Outcome(process.waitFor(), output)
    }

    // A run's home is not the project's yet: Android's WasmView gives a
    // guest none (its files are not kept).
    override suspend fun run(project: String): String {
        val wasm = lastBuild ?: throw IllegalStateException("nothing built yet")
        // The activity reads the file later, after startActivity returns.
        // Give each project its own snapshot of the published module. A
        // subsequent atomic replacement of UserApp.wasm leaves it intact.
        val key = android.util.Base64.encodeToString(project.toByteArray(),
            android.util.Base64.URL_SAFE or android.util.Base64.NO_WRAP or android.util.Base64.NO_PADDING)
        val snapshot = File(context.cacheDir, "shaker-run-$key.wasm")
        if (snapshot.exists() && !snapshot.delete()) throw IllegalStateException("Cannot refresh app snapshot")
        try {
            android.system.Os.link(wasm.absolutePath, snapshot.absolutePath)
        } catch (e: android.system.ErrnoException) {
            wasm.copyTo(snapshot)
        }
        start(snapshot, launchEnvironment(), project)
        return "running"
    }

    /** The launch's ISO_ variables (a proof's ISO_SHAKER_CANNED_NETWORK
     *  among them), KEY=VALUE a line, for the run: it is a process of its
     *  own, and gets them as the other hosts' runs do. Os.environ() reads
     *  them as they are now; System.getenv() is the JVM's copy from before
     *  the activity set the intent's ISO_ extras. */
    private fun launchEnvironment(): String =
        android.system.Os.environ().filter { it.startsWith("ISO_") && '\n' !in it }.joinToString("\n")

    /** The run's window (RunActivity, a process of its own) over [wasm], for
     *  the project [project] (names its run's keychain namespace). */
    private fun start(wasm: File, environment: String, project: String) {
        Handler(Looper.getMainLooper()).post {
            ShakerRun.running = true
            context.startActivity(
                android.content.Intent(context, RunActivity::class.java)
                    .putExtra(RunActivity.EXTRA_WASM, wasm.absolutePath)
                    .putExtra(RunActivity.EXTRA_ENVIRONMENT, environment)
                    .putExtra(RunActivity.EXTRA_PROJECT, project)
                    .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    // The app compiles (with the toolchain staged).
    override fun capabilities(): String = if (webSite.packaged) "projects,web-run" else "projects"

    override fun stop() {
        Handler(Looper.getMainLooper()).post {
            ShakerRun.running = false
            // The run's process goes with its window.
            val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
            for (process in manager.runningAppProcesses ?: emptyList()) {
                if (process.processName == context.packageName + ":run") android.os.Process.killProcess(process.pid)
            }
        }
    }

    override fun logs(): String = ""

    /** What a web run serves (the shared app's WebRunServer): the site and
     *  the current build. */
    override fun webRunSite(): String = webSite.directory()
    override fun lastBuildPath(): String = lastBuild?.path ?: ""

    override fun toolchainStatus(): String = status

    /** The projects as the app kept them before 0.31 (its file service's
     *  sandbox: shaker/<id>/App.swift, chat.json, projects.json), path ->
     *  base64, for the app's store to move once. Left in place. */
    override fun legacyFiles(): String {
        val sandbox = File(context.filesDir, "sandbox/shaker")
        val files = JSONObject()
        File(sandbox, "shaker").walkTopDown().filter { it.isFile }.forEach { file ->
            files.put(file.relativeTo(sandbox).invariantSeparatorsPath,
                android.util.Base64.encodeToString(file.readBytes(), android.util.Base64.NO_WRAP))
        }
        return files.toString()
    }

    // Driving the running build (the agent's ui_tree / tap / …) is not wired
    // on Android yet: the agent is told so.
    override fun uiTree(): String = "ui_tree is not available on Android yet"
    override suspend fun tap(target: String): String = "tap is not available on Android yet"
    override suspend fun typeText(target: String, text: String): String = "type_text is not available on Android yet"
    override suspend fun submit(target: String): String = "submit is not available on Android yet"
    override suspend fun swipe(target: String, dx: Double, dy: Double): String = "swipe is not available on Android yet"
}

/** The run cover's surface: the build is in its own window (RunActivity);
 *  this reports "stopped" once that window has closed, so the cover follows. */
@Composable
private fun RunSurfaceView(modifier: Modifier, edit: String) {
    val running = ShakerRun.running
    // A cover over a Metal surface has its own event route.
    val events = LocalIsoEvents.current
    androidx.compose.runtime.LaunchedEffect(running, edit, events) {
        if (!running) AppHostViews.report(edit, "stopped", events)
    }
    Text(if (running) "Running in its own window…" else "Stopped", modifier = modifier.padding(24.dp))
}
