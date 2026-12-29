// The web-run page on Android: the iPhone's bundled site (index.html, the DOM
// renderer, the generic iso_hot host) as assets/web_site.zip, unpacked into
// the app's files once per installed build. The shared app serves it with
// the last build (shared/app/WebRunServer.swift) and shows the page in its
// web-run sheet, as on the iPhone and the Mac.

package dev.isomer.runtime

import android.content.Context
import java.io.File
import java.util.zip.ZipInputStream

class WebRunSite(private val context: Context) {
    private val site = File(context.filesDir, "web_site")

    val packaged: Boolean by lazy { try { context.assets.open("web_site.zip").close(); true } catch (_: Exception) { false } }

    /** The unpacked site, "" when the APK carries none. */
    @Synchronized fun directory(): String {
        if (!packaged) return ""
        val marker = File(site, ".version")
        val version = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime.toString()
        if (marker.exists() && marker.readText() == version) return site.path
        site.deleteRecursively()
        site.mkdirs()
        ZipInputStream(context.assets.open("web_site.zip")).use { zip ->
            var entry = zip.nextEntry
            while (entry != null) {
                val target = File(site, entry.name)
                if (!target.canonicalPath.startsWith(site.canonicalPath)) throw IllegalStateException("bad path ${entry.name}")
                if (entry.isDirectory) target.mkdirs() else { target.parentFile?.mkdirs(); target.outputStream().use { zip.copyTo(it) } }
                entry = zip.nextEntry
            }
        }
        marker.writeText(version)
        return site.path
    }
}
