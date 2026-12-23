package com.shian1000.music_database_app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.os.storage.StorageManager
import android.os.storage.StorageVolume
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.system.ErrnoException
import android.system.OsConstants
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileNotFoundException
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * "Kopiuj na USB" (`lib/src/data/usb_storage.dart`), on the `music_database_app/usb` channel: the
 * USB drives plugged into the phone, the folder picked on each and copying files there. Lives
 * with the engine, so copying goes on without the activity.
 *
 * Android shows apps no path of a USB drive (unlike an SD card's), so its folder is picked in the
 * system's own picker, which lends it to the app for good; that permission belongs to one drive,
 * so each drive has its own folder, kept here by the drive's id.
 */
class UsbStorageBridge(val messenger: BinaryMessenger, private val context: Context) :
    MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "music_database_app/usb")
    private val storage = context.getSystemService(StorageManager::class.java)
    private val prefs = context.getSharedPreferences("usb_folders", Context.MODE_PRIVATE)
    private val main = Handler(Looper.getMainLooper())
    private val cancelled = AtomicBoolean()

    /** One file at a time, at background priority, so music and the screen go first. */
    private val worker = Executors.newSingleThreadExecutor { task ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            task.run()
        }, "UsbCopy")
    }

    /** The drive whose folder is being picked, and who waits for it. */
    private var picking: Pair<String, MethodChannel.Result>? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = lookSoon()
    }

    init {
        channel.setMethodCallHandler(this)
        val usb = IntentFilter(UsbManager.ACTION_USB_DEVICE_ATTACHED).apply {
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        val media = IntentFilter(Intent.ACTION_MEDIA_MOUNTED).apply {
            addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_REMOVED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL)
            addAction(Intent.ACTION_MEDIA_EJECT)
            addDataScheme("file")
        }
        for (filter in listOf(usb, media)) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(receiver, filter)
            }
        }
    }

    fun dispose() {
        context.unregisterReceiver(receiver)
        main.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
    }

    /**
     * Tells Dart to look at the drives again, now and a few times more: Android says a USB device
     * was plugged in seconds before its storage can be used, and doesn't announce that storage to
     * apps which can't see its path.
     */
    private fun lookSoon() {
        main.removeCallbacksAndMessages(CHANGED)
        for (delay in longArrayOf(0, 1000, 2500, 5000, 10000, 20000)) {
            main.postAtTime(
                { channel.invokeMethod("changed", null) },
                CHANGED,
                SystemClock.uptimeMillis() + delay,
            )
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "drives" -> result.success(drives())
            "pickFolder" -> pickFolder(call.argument<String>("drive")!!, result)
            "cancel" -> {
                cancelled.set(true)
                result.success(null)
            }
            "list" -> inBackground(call.argument<String>("drive")!!, result) { list(it) }
            "copy" -> {
                val from = call.argument<String>("from")!!
                val name = call.argument<String>("name")!!
                cancelled.set(false)
                inBackground(call.argument<String>("drive")!!, result) { copy(it, from, name) }
            }
            else -> result.notImplemented()
        }
    }

    /** The plugged drives, then those with a folder that aren't plugged in now. */
    private fun drives(): List<Map<String, Any?>> {
        val plugged = usbVolumes().map { volume ->
            val id = volume.uuid!!
            val name = volume.getDescription(context) ?: id
            if (folderOf(id) != null) prefs.edit().putString("$id$NAME", name).apply()
            describe(id, name, true)
        }
        val ids = plugged.map { it["id"] }.toSet()
        val away = prefs.all.keys.filter { it.endsWith(TREE) }.map { it.removeSuffix(TREE) }
            .filter { it !in ids && folderOf(it) != null }
            .map { describe(it, prefs.getString("$it$NAME", null) ?: it, false) }
        return plugged + away
    }

    private fun describe(id: String, name: String, plugged: Boolean) = mapOf(
        "id" to id,
        "name" to name,
        "plugged" to plugged,
        // What follows the drive's id in the folder's id: "1234-ABCD:Music/Car".
        "folder" to folderOf(id)?.let {
            DocumentsContract.getTreeDocumentId(it).substringAfter(':', "")
        },
    )

    /**
     * Android doesn't say which removable storage is USB. An SD card gives apps a folder of their
     * own and USB drives don't; on phones where they do, the drive's name says USB.
     */
    private fun usbVolumes(): List<StorageVolume> {
        val own = context.getExternalFilesDirs(null).filterNotNull().map { it.path }
        return storage.storageVolumes.filter { volume ->
            val id = volume.uuid
            id != null && volume.isRemovable && !volume.isPrimary && !volume.isEmulated &&
                volume.state == Environment.MEDIA_MOUNTED &&
                (own.none { it.contains("/$id/", ignoreCase = true) } ||
                    volume.getDescription(context).orEmpty().contains("USB", ignoreCase = true))
        }
    }

    private fun isPlugged(id: String) = usbVolumes().any { it.uuid == id }

    /** The folder picked on drive [id], while Android still lends it to the app. */
    private fun folderOf(id: String): Uri? {
        val uri = prefs.getString("$id$TREE", null)?.let(Uri::parse) ?: return null
        return uri.takeIf {
            context.contentResolver.persistedUriPermissions
                .any { it.uri == uri && it.isWritePermission && it.isReadPermission }
        }
    }

    private fun pickFolder(id: String, result: MethodChannel.Result) {
        val activity = MainActivity.current()
        val volume = usbVolumes().firstOrNull { it.uuid == id }
        if (activity == null || volume == null) {
            result.error(if (volume == null) GONE else FAILED, "Nothing to pick on or in", null)
            return
        }
        picking?.second?.success(null)
        picking = id to result
        // From Android 10 the picker opens on the drive itself.
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            volume.createOpenDocumentTreeIntent()
        } else {
            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        }
        try {
            activity.startActivityForResult(intent, PICK_REQUEST)
        } catch (e: ActivityNotFoundException) {
            picking = null
            result.error(FAILED, e.toString(), null)
        }
    }

    /** From [MainActivity.onActivityResult]: true when the folder was picked, null when not. */
    fun picked(resultCode: Int, data: Intent?) {
        val (id, result) = picking ?: return
        picking = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        val volume = DocumentsContract.getTreeDocumentId(uri).substringBefore(':')
        if (uri.authority != EXTERNAL_STORAGE || !volume.equals(id, ignoreCase = true)) {
            result.error("other_storage", "Picked outside the drive", null)
            return
        }
        try {
            val before = folderOf(id)
            context.contentResolver.takePersistableUriPermission(uri, ACCESS)
            if (before != null && before != uri) {
                context.contentResolver.releasePersistableUriPermission(before, ACCESS)
            }
            prefs.edit().putString("$id$TREE", uri.toString()).apply()
            result.success(true)
        } catch (e: SecurityException) {
            result.error(FAILED, e.toString(), null)
        }
    }

    /** Runs [work] on drive [id]'s folder, telling Dart why it failed. */
    private fun inBackground(id: String, result: MethodChannel.Result, work: (Uri) -> Any?) {
        val tree = folderOf(id)
        if (tree == null) {
            result.error(if (isPlugged(id)) NO_FOLDER else GONE, "No folder on the drive", null)
            return
        }
        worker.execute {
            try {
                val value = work(tree)
                main.post { result.success(value) }
            } catch (e: Exception) {
                val code = when {
                    e is CancelledException -> "cancelled"
                    !isPlugged(id) -> GONE
                    e is NoFolderException -> NO_FOLDER
                    isFull(e) -> "full"
                    else -> FAILED
                }
                main.post { result.error(code, e.toString(), null) }
            }
        }
    }

    private fun folderDocument(tree: Uri): Uri = DocumentsContract
        .buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    /** The names and sizes of the files in the folder. */
    private fun list(tree: Uri): Map<String, Long> {
        val resolver = context.contentResolver
        try {
            // Listing a folder deleted from the drive gives nothing instead of failing.
            resolver.query(
                folderDocument(tree), arrayOf(Document.COLUMN_DOCUMENT_ID), null, null, null,
            ).use { if (it == null || !it.moveToFirst()) throw NoFolderException() }
        } catch (e: IllegalArgumentException) {
            // How the storage provider's FileNotFoundException arrives.
            throw NoFolderException()
        } catch (e: SecurityException) {
            throw NoFolderException()
        }
        val found = HashMap<String, Long>()
        resolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(
                tree, DocumentsContract.getTreeDocumentId(tree),
            ),
            arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_DOCUMENT_ID),
            null, null, null,
        )?.use {
            while (it.moveToNext()) {
                val name = it.getString(0) ?: continue
                if (name.endsWith(PART)) {
                    // Left by a drive pulled out while copying.
                    delete(DocumentsContract.buildDocumentUriUsingTree(tree, it.getString(2)))
                } else {
                    found[name] = it.getLong(1)
                }
            }
        }
        return found
    }

    /**
     * Copies [from] to the folder as [name] (free there, says Dart). Written under another name
     * first, so a half-copied song never looks like a whole one.
     */
    private fun copy(tree: Uri, from: String, name: String): Any? {
        val resolver = context.contentResolver
        val file = File(from)
        val total = file.length()
        val part = DocumentsContract.createDocument(
            resolver, folderDocument(tree), "application/octet-stream", "$name$PART",
        ) ?: throw IOException("The drive refused a new file")
        try {
            val out = resolver.openFileDescriptor(part, "w")
                ?: throw FileNotFoundException(part.toString())
            out.use {
                FileInputStream(file).use { input ->
                    val output = FileOutputStream(it.fileDescriptor)
                    val buffer = ByteArray(256 * 1024)
                    var done = 0L
                    var synced = 0L
                    // Android takes a whole song into the phone's memory at once and writes it to
                    // the drive later: only what was synced is really there, so that's what the
                    // progress counts. At most 50 times a file, since each one costs a moment.
                    val step = maxOf(512L * 1024, total / 50)
                    while (true) {
                        if (cancelled.get()) throw CancelledException()
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        done += read
                        if (done - synced >= step) {
                            it.fileDescriptor.sync()
                            synced = done
                            val percent = if (total > 0) (done * 100 / total).toInt() else 0
                            main.post { channel.invokeMethod("copyProgress", percent) }
                        }
                    }
                    // The rest too, or the drive could be pulled out before it's written.
                    it.fileDescriptor.sync()
                }
            }
            DocumentsContract.renameDocument(resolver, part, name)
        } catch (e: Exception) {
            delete(part)
            throw e
        }
        return null
    }

    private fun delete(document: Uri) {
        try {
            DocumentsContract.deleteDocument(context.contentResolver, document)
        } catch (e: Exception) {
            Log.w("UsbStorage", "Unfinished copy not deleted: $e")
        }
    }

    private fun isFull(e: Throwable): Boolean = generateSequence(e) { it.cause }
        .any { it is ErrnoException && it.errno == OsConstants.ENOSPC }

    private class CancelledException : Exception()
    private class NoFolderException : Exception()

    companion object {
        const val PICK_REQUEST = 4310
        private const val EXTERNAL_STORAGE = "com.android.externalstorage.documents"
        private const val ACCESS =
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        private const val TREE = ".tree"
        private const val NAME = ".name"
        private const val PART = ".leina-part"
        private const val GONE = "gone"
        private const val NO_FOLDER = "no_folder"
        private const val FAILED = "failed"
        private val CHANGED = Any()
    }
}
