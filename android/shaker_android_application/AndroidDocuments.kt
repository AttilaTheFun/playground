package dev.isomer.runtime

import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.coroutines.Continuation
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.suspendCoroutine

/** Files cross the application boundary only via the system document
 *  picker. No durable URI grant or shared-storage permission is needed. */
class AndroidDocuments(activity: ComponentActivity, private val compiler: AndroidShakerHost) : AndroidProjectService {
    private val context = activity.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var choosing: Continuation<String>? = null
    private var choosingLimit = 0
    private var saving: ByteArray? = null
    private var officeResult: Continuation<Boolean>? = null
    private val pptx = "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    private val docx = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    private val xlsx = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    private var playing: AudioTrack? = null

    override fun examplesZIP(): String = runCatching {
        context.assets.open("Examples.zip").use { Base64.encodeToString(it.readBytes(), Base64.NO_WRAP) }
    }.getOrDefault("")

    private val open = activity.registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val pending = choosing ?: return@registerForActivityResult
        val limit = choosingLimit
        choosing = null
        if (uri == null) {
            pending.resume("")
            return@registerForActivityResult
        }
        thread(name = "shaker-import") {
            try {
                val output = ByteArrayOutputStream()
                checkNotNull(context.contentResolver.openInputStream(uri)).use { input ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        require(output.size() + count <= limit) { "Choose a file up to ${limit / 1024 / 1024} MiB." }
                        output.write(buffer, 0, count)
                    }
                }
                check(output.size() > 0) { "Choose a nonempty file." }
                pending.resume(Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP))
            } catch (error: Exception) {
                pending.resumeWithException(error)
            }
        }
    }

    override suspend fun chooseZIP(): String =
        choose(arrayOf("application/zip", "application/x-zip-compressed"), 26 * 1024 * 1024)

    override suspend fun chooseMedia(image: Boolean): String = choose(
        if (image) arrayOf("image/bmp", "image/x-ms-bmp") else arrayOf("audio/wav", "audio/x-wav", "audio/wave"),
        4 * 1024 * 1024
    )

    override suspend fun chooseOffice(format: String): String = when (format) {
        "image" -> choose(arrayOf("image/png", "image/jpeg"), 4 * 1024 * 1024)
        "pptx" -> choose(arrayOf(pptx), 32 * 1024 * 1024)
        "docx" -> choose(arrayOf(docx), 32 * 1024 * 1024)
        "xlsx" -> choose(arrayOf(xlsx), 32 * 1024 * 1024)
        "csv" -> choose(arrayOf("text/csv", "text/comma-separated-values", "text/plain"), 8 * 1024 * 1024)
        "tsv" -> choose(arrayOf("text/tab-separated-values", "text/plain"), 8 * 1024 * 1024)
        else -> ""
    }

    private suspend fun choose(types: Array<String>, limit: Int): String = suspendCoroutine { pending ->
        main.post {
            if (choosing != null) {
                pending.resumeWithException(IllegalStateException("A document picker is already open."))
            } else {
                choosing = pending
                choosingLimit = limit
                try { open.launch(types) }
                catch (error: Exception) {
                    choosing = null
                    pending.resumeWithException(error)
                }
            }
        }
    }

    private val zip = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { save(it) }
    private val swift = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { save(it) }

    private val bitmap = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("image/bmp")) { save(it) }
    private val sound = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("audio/wav")) { save(it) }
    private val slides = activity.registerForActivityResult(ActivityResultContracts.CreateDocument(pptx)) { save(it) }
    private val word = activity.registerForActivityResult(ActivityResultContracts.CreateDocument(docx)) { save(it) }
    private val excel = activity.registerForActivityResult(ActivityResultContracts.CreateDocument(xlsx)) { save(it) }
    private val csv = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { save(it) }
    private val tsv = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("text/tab-separated-values")) { save(it) }
    private val pdf = activity.registerForActivityResult(ActivityResultContracts.CreateDocument("application/pdf")) { save(it) }

    private fun save(uri: android.net.Uri?) {
        val bytes = saving ?: return
        val result = officeResult
        saving = null
        officeResult = null
        if (uri == null) {
            result?.resume(false)
            return
        }
        thread(name = "shaker-export") {
            try {
                checkNotNull(context.contentResolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                result?.resume(true)
            } catch (error: Exception) {
                if (result != null) result.resumeWithException(error) else failed()
            }
        }
    }

    private fun failed() {
        main.post { Toast.makeText(context, "Couldn’t save this copy. Your project is still in Shaker.", Toast.LENGTH_LONG).show() }
    }

    private fun export(name: String, bytes: ByteArray, picker: androidx.activity.result.ActivityResultLauncher<String>,
                       result: Continuation<Boolean>? = null) {
        main.post {
            if (saving != null) {
                if (result != null) result.resumeWithException(IllegalStateException("A save is already in progress."))
                else failed()
            } else {
                saving = bytes
                officeResult = result
                try { picker.launch(name) }
                catch (error: Exception) {
                    saving = null
                    officeResult = null
                    if (result != null) result.resumeWithException(error) else failed()
                }
            }
        }
    }

    override fun downloadZIP(name: String, base64: String) = export(name, Base64.decode(base64, Base64.DEFAULT), zip)
    override fun downloadSource(name: String, text: String) = export(name, text.toByteArray(), swift)
    override fun downloadMedia(image: Boolean, base64: String) =
        export(if (image) "Image.bmp" else "Sound.wav", Base64.decode(base64, Base64.DEFAULT), if (image) bitmap else sound)

    override suspend fun downloadOffice(name: String, base64: String): Boolean = suspendCoroutine { result ->
        val picker = when (name.substringAfterLast('.').lowercase()) {
            "pdf" -> pdf
            "pptx" -> slides
            "docx" -> word
            "xlsx" -> excel
            "csv" -> csv
            "tsv" -> tsv
            else -> return@suspendCoroutine result.resume(false)
        }
        export(name, Base64.decode(base64, Base64.DEFAULT), picker, result)
    }

    override fun stopMedia() {
        main.post { playing?.release(); playing = null }
    }

    // Only canonical, rendered PCMBuffer.wav() data crosses this bridge.
    // Original files are decoded and bounded in ShakerMedia before playback.
    override suspend fun playMedia(base64: String): Unit = suspendCoroutine { pending ->
        main.post {
            playing?.release()
            playing = null
            try {
                val bytes = Base64.decode(base64, Base64.DEFAULT)
                val header = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                val count = bytes.size - 44
                val channels = header.getShort(22).toInt()
                require(count > 0 && header.getInt(40) == count && channels in 1..2)
                val format = AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(header.getInt(24))
                    .setChannelMask(if (channels == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO)
                    .build()
                val track = AudioTrack.Builder().setAudioFormat(format)
                    .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(count).build()
                playing = track
                check(track.write(bytes, 44, count) == count)
                track.play()
                pending.resume(Unit)
            } catch (error: Exception) {
                playing?.release()
                playing = null
                pending.resumeWithException(error)
            }
        }
    }

    override suspend fun compilerSetup(): String = compiler.compilerSetup()
    override suspend fun compilerStep(id: String, link: Boolean, arguments: String): String =
        compiler.compilerStep(id, link, arguments)
    override suspend fun publishApplication(id: String) = compiler.publishApplication(id)
}
