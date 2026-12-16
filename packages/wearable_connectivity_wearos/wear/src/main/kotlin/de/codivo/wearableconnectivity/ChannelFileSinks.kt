package de.codivo.wearableconnectivity

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import androidx.annotation.RequiresApi
import java.io.IOException
import java.io.OutputStream

/**
 * `Download/<relativePath>/<fileName>` in the shared Downloads collection. An app needs no permission
 * for its own MediaStore entries on API 29+. MediaStore may rename on a name clash, so the returned
 * content uri is authoritative, not the requested name.
 */
@RequiresApi(Build.VERSION_CODES.Q)
internal class DownloadsSink(
    private val context: Context,
    private val relativePath: String,
    private val fileName: String
) : ChannelFileSink {
    private var uri: Uri? = null

    override fun open(): OutputStream {
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeTypeOf(fileName))
            put(
                MediaStore.Downloads.RELATIVE_PATH,
                if (relativePath.isEmpty()) Environment.DIRECTORY_DOWNLOADS
                else Environment.DIRECTORY_DOWNLOADS + "/" + relativePath
            )
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val resolver = context.contentResolver
        val inserted = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("MediaStore refused to create $fileName")
        uri = inserted
        return resolver.openOutputStream(inserted)
            ?: throw IOException("Unable to open $inserted for writing")
    }

    override fun commit(): String {
        val inserted = uri ?: throw IOException("Nothing was written")
        val values = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
        if (context.contentResolver.update(inserted, values, null, null) != 1) {
            throw IOException("Unable to publish $inserted")
        }
        return inserted.toString()
    }

    override fun discard() {
        val inserted = uri ?: return
        try {
            context.contentResolver.delete(inserted, null, null)
        } catch (_: Exception) {
        }
    }

    private fun mimeTypeOf(name: String): String {
        val extension = name.substringAfterLast('.', "").lowercase()
        return MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"
    }
}

/** Sink for a sender requested storage target, or null when it cannot be honoured on this device. */
internal fun storageSinkOf(context: Context, storage: ChannelStorage): ChannelFileSink? =
    when (storage) {
        ChannelStorage.None -> null
        is ChannelStorage.Downloads ->
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                DownloadsSink(context, storage.relativePath, storage.fileName)
            } else {
                null
            }
    }
