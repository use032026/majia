package com.vtrfx.lite

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.net.URI
import java.util.UUID

internal class MediaError(val code: String) : Exception()

/** I/O runs on one worker. Never use a display name to resolve a provider URI. */
internal class MediaFiles(private val context: Context) {
    private val imports = File(context.filesDir, "Ferry")
    private val outputs = File(context.filesDir, "Outputs")
    private val staging = File(context.cacheDir, "playlist")
    private val resolver = context.contentResolver

    fun root(): String {
        for (dir in listOf(imports, outputs)) {
            if (!dir.isDirectory && !dir.mkdirs()) throw MediaError("storage")
        }
        releaseFolder()
        return context.filesDir.path
    }

    fun local(path: String?): File {
        val file = File(path ?: throw MediaError("read")).canonicalFile
        if (!file.isFile || listOf(imports, outputs).none { file.path.startsWith(it.canonicalPath + "/") }) {
            throw MediaError("read")
        }
        return file
    }

    private fun granted(uri: Uri): Uri {
        if (uri.scheme != "content" || uri.authority.isNullOrBlank() ||
            uri.authority?.substringAfterLast('@') == "${context.packageName}.files") {
            throw MediaError("unsupported")
        }
        return uri
    }

    private fun nameFor(uri: Uri, videoOnly: Boolean): String {
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }.orEmpty()
        if (name.isNotEmpty() && !safeName(name)) throw MediaError("unsupported")
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext in setOf("mp4", "m4v", "mov") || (!videoOnly && ext == "m3u8")) return name
        if (ext.isNotBlank()) throw MediaError("unsupported")
        return when (resolver.getType(uri)?.lowercase()) {
            "video/mp4", "video/x-m4v" -> "Video.mp4"
            "video/quicktime" -> "Video.mov"
            "application/vnd.apple.mpegurl", "application/x-mpegurl",
            "audio/mpegurl", "audio/x-mpegurl" -> if (!videoOnly) "Playlist.m3u8" else throw MediaError("unsupported")
            else -> throw MediaError("unsupported")
        }
    }

    private fun safeName(s: String): Boolean = s.isNotEmpty() && !s.startsWith(".") &&
        s.none { it == '/' || it == '\\' || it.isISOControl() } && s.toByteArray().size <= 255

    private fun copyIn(uri: Uri, to: File, limit: Long) {
        val input = resolver.openInputStream(uri) ?: throw MediaError("read")
        input.use {
            val buf = ByteArray(128 * 1024)
            var size = 0L
            to.outputStream().use { output ->
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    size += n
                    if (size > limit) throw MediaError("unsupported")
                    output.write(buf, 0, n)
                }
            }
            if (size == 0L) throw MediaError("read")
        }
    }

    // All selections become private copies before the picker grant expires.
    fun importAll(uris: List<Uri>, videoOnly: Boolean): List<Map<String, String>> {
        if (uris.size !in 1..20) throw MediaError("unsupported")
        val id = UUID.randomUUID().toString()
        val temp = File(imports, ".$id")
        val ready = File(imports, id)
        if (!temp.mkdirs()) throw MediaError("storage")
        try {
            val entries = uris.mapIndexed { i, uri ->
                val name = nameFor(granted(uri), videoOnly)
                val relative = if (uris.size == 1) name else "$i/$name"
                val file = File(temp, relative)
                file.parentFile!!.mkdirs()
                copyIn(uri, file, if (name.endsWith(".m3u8", true)) 4L shl 20 else Long.MAX_VALUE)
                mapOf("name" to name, "path" to File(ready, relative).path)
            }
            if (!temp.renameTo(ready)) throw MediaError("storage")
            return entries
        } finally {
            if (temp.exists()) temp.deleteRecursively()
        }
    }

    fun releaseFolder() {
        if (staging.exists()) staging.deleteRecursively()
    }

    // Only traverse entries referenced by this exact playlist and one level of
    // variant playlists. No directory-wide copies or lasting provider grants.
    fun folder(uri: Uri, original: File): String {
        val tree = granted(uri)
        if (!original.extension.equals("m3u8", true) || !DocumentsContract.isTreeUri(tree)) {
            throw MediaError("folder")
        }
        releaseFolder()
        if (!staging.mkdirs()) throw MediaError("storage")
        val target = File(staging, original.name)
        try {
            val folders = mutableMapOf<String, Map<String, String>>()
            var count = 0
            fun document(relative: String): Uri {
                var id = DocumentsContract.getTreeDocumentId(tree)
                for (part in relative.split('/')) {
                    if (!safeName(part)) throw MediaError("folder")
                    val children = folders.getOrPut(id) {
                        val fields = arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                            DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                        val query = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
                        val found = mutableMapOf<String, String>()
                        resolver.query(query, fields, null, null, null)?.use {
                            while (it.moveToNext()) {
                                if (++count > 100000) throw MediaError("folder")
                                val name = it.getString(0) ?: continue
                                if (found.put(name, it.getString(1)) != null) throw MediaError("folder")
                            }
                        } ?: throw MediaError("folder")
                        found
                    }
                    id = children[part] ?: throw FileNotFoundException()
                }
                return DocumentsContract.buildDocumentUriUsingTree(tree, id)
            }
            copyIn(document(original.name), target, 4L shl 20)
            if (!original.readBytes().contentEquals(target.readBytes())) throw MediaError("folder")

            var variants = 0
            var items = 0
            fun collect(playlist: File, master: Boolean) {
                val base = URI("file", "", "/" + playlist.relativeTo(staging).path, null)
                var next: String? = null
                val lines = playlist.readLines()
                if (lines.firstOrNull()?.trim() != "#EXTM3U") throw MediaError("folder")
                for (raw in lines) {
                    val line = raw.trim()
                    if (line.isEmpty()) continue
                    val kind: String
                    val ref: String
                    when {
                        line.startsWith("#EXT-X-STREAM-INF:") -> { next = "list"; continue }
                        line.startsWith("#EXTINF:") -> { next = "media"; continue }
                        line.startsWith("#EXT-X-MAP:") -> {
                            kind = "init"
                            ref = Regex("""URI="([^"]+)"""").find(line)?.groupValues?.get(1) ?: continue
                        }
                        line.startsWith("#") -> continue
                        else -> { kind = next ?: continue; ref = line; next = null }
                    }
                    if (kind == "list" && (!master || ++variants > 128)) throw MediaError("folder")
                    if (++items > 50150) throw MediaError("folder")
                    val source = URI(ref)
                    if (source.isAbsolute) continue // Dart validates remote origins before fetching.
                    if (source.rawAuthority != null || source.path?.startsWith("/") != false ||
                        source.rawQuery != null || source.fragment != null) throw MediaError("folder")
                    val relative = base.resolve(source).path.removePrefix("/")
                    val parts = relative.split('/')
                    if (parts.size > 32 || parts.any { !safeName(it) }) throw MediaError("folder")
                    val file = File(staging, relative)
                    val limit = if (kind == "media") 48L shl 20 else 4L shl 20
                    if (file.extension.lowercase() !in when (kind) {
                        "list" -> setOf("m3u8")
                        else -> setOf("ts","m4s","mp4","m4v")
                    }) throw MediaError("folder")
                    if (file.exists()) continue
                    file.parentFile!!.mkdirs()
                    try {
                        copyIn(document(relative), file, limit)
                    } catch (_: FileNotFoundException) {
                        file.delete()
                        continue // Leave missing entries for Dart's selected-stream diagnostics.
                    }
                    if (kind == "list") collect(file, false)
                }
            }
            collect(target, true)
            return target.path
        } catch (e: Exception) {
            releaseFolder()
            if (e is IOException && e.message.orEmpty().contains("ENOSPC")) throw MediaError("storage")
            throw MediaError("folder")
        }
    }

    fun save(file: File, uri: Uri) {
        val out = resolver.openOutputStream(granted(uri), "wt") ?: throw MediaError("save")
        out.use { file.inputStream().use { input -> input.copyTo(out, 128 * 1024) } }
    }

    fun saveToGallery(file: File) {
        val video = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val data = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
            put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/VTRFX")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(video, data) ?: throw MediaError("save")
        try {
            save(file, uri)
            data.clear()
            data.put(MediaStore.MediaColumns.IS_PENDING, 0)
            if (resolver.update(uri, data, null, null) != 1) throw MediaError("save")
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }
}
