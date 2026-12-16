package de.codivo.wearableconnectivity

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Where the receiver stores an incoming file. Chosen by the sender, travels in the WOC2 header. */
sealed class ChannelStorage {
    object None : ChannelStorage()

    /** `Download/<relativePath>/<fileName>` via MediaStore. An empty relativePath is the Download root. */
    data class Downloads(val relativePath: String, val fileName: String) : ChannelStorage()
}

internal data class ChannelHeader(val payloadLength: Long, val storage: ChannelStorage)

/**
 * Wire format of a channel file transfer ("WOC2"), shared by the core and the headless service.
 *
 * Sender to receiver: `int` magic, `long` payload length, `byte` storage type and, for
 * [ChannelStorage.Downloads], `writeUTF(relativePath)` + `writeUTF(fileName)`, then the payload.
 * Receiver to sender: one ack byte once the payload is persisted. The sender closes the channel
 * after reading it; the receiver never closes on success.
 *
 * Pure java.io on purpose, so it is unit testable without Play Services.
 */
internal object ChannelFraming {
    /** "WOC2". Lets a receiver reject a foreign sender instead of misreading its length prefix. */
    private const val MAGIC = 0x574F4332
    const val CHUNK_SIZE = 32 * 1024

    private const val STORAGE_NONE: Byte = 0
    private const val STORAGE_DOWNLOADS: Byte = 1
    private const val ACK_PERSISTED = 1
    private const val ACK_FAILED = 0

    fun writeHeader(output: OutputStream, header: ChannelHeader) {
        val data = DataOutputStream(output)
        data.writeInt(MAGIC)
        data.writeLong(header.payloadLength)
        when (val storage = header.storage) {
            ChannelStorage.None -> data.writeByte(STORAGE_NONE.toInt())
            is ChannelStorage.Downloads -> {
                data.writeByte(STORAGE_DOWNLOADS.toInt())
                data.writeUTF(storage.relativePath)
                data.writeUTF(storage.fileName)
            }
        }
    }

    /** Throws [IOException] for a foreign or malformed header, including an invalid storage target. */
    fun readHeader(input: InputStream): ChannelHeader {
        val data = DataInputStream(input)
        val magic = data.readInt()
        if (magic != MAGIC) {
            throw IOException("Unknown channel framing, the sender does not speak WOC2")
        }
        val length = data.readLong()
        if (length < 0) {
            throw IOException("Invalid payload length $length")
        }
        val storage = when (val type = data.readByte()) {
            STORAGE_NONE -> ChannelStorage.None
            STORAGE_DOWNLOADS -> {
                val relativePath = data.readUTF()
                val fileName = data.readUTF()
                validateStorage(relativePath, fileName)?.let { throw IOException(it) }
                ChannelStorage.Downloads(relativePath, fileName)
            }
            else -> throw IOException("Unknown storage type $type")
        }
        return ChannelHeader(length, storage)
    }

    /**
     * Copies exactly [length] bytes, or fewer when the stream ends early. Returns the copied count;
     * the caller decides whether a short count is a failure.
     */
    fun copyPayload(
        input: InputStream,
        output: OutputStream,
        length: Long,
        onProgress: (Long) -> Unit
    ): Long {
        val buffer = ByteArray(CHUNK_SIZE)
        var copied = 0L
        while (copied < length) {
            val remaining = length - copied
            val readSize = if (remaining < buffer.size) remaining.toInt() else buffer.size
            val read = input.read(buffer, 0, readSize)
            if (read < 0) break
            output.write(buffer, 0, read)
            copied += read
            onProgress(copied)
        }
        return copied
    }

    fun writeAck(output: OutputStream, persisted: Boolean) {
        output.write(if (persisted) ACK_PERSISTED else ACK_FAILED)
        output.flush()
    }

    /** True only for an explicit "persisted" ack. End of stream or an IO error count as not persisted. */
    fun readAck(input: InputStream): Boolean = try {
        input.read() == ACK_PERSISTED
    } catch (_: IOException) {
        false
    }

    /** Returns null when valid, otherwise the reason. */
    fun validateStorage(relativePath: String, fileName: String): String? {
        if (fileName.isEmpty() || fileName == "." || fileName == ".." ||
            fileName.contains('/') || fileName.contains('\\')
        ) {
            return "Invalid file name '$fileName'"
        }
        if (relativePath.isEmpty()) {
            return null
        }
        if (relativePath.contains('\\') ||
            relativePath.split('/').any { it.isEmpty() || it == "." || it == ".." }
        ) {
            return "Invalid relative path '$relativePath'"
        }
        return null
    }
}
