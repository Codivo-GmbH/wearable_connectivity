package de.codivo.wearableconnectivity

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import java.io.Closeable
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean

/** At most ~10 progress events per second per transfer. */
private const val PROGRESS_INTERVAL_MS = 100L

/** appSpecificErrorCode sent to the remote side when the local side cancels. */
internal const val CHANNEL_APP_ERROR_CANCELLED = 1

/** appSpecificErrorCode sent to the remote side when the local side hit an IO error. */
internal const val CHANNEL_APP_ERROR_FAILED = 2

/**
 * How long a sender waits for the receiver's ack after its last write. Fixed, because the Channel
 * API buffers only ~96 KB ahead of the reader (measured in the fork), so flush() returns close to
 * the receiver's end of the payload whatever the file size.
 */
internal const val CHANNEL_ACK_TIMEOUT_MS = 60_000L

/** A file in an app private directory; the target when the sender asked for no storage. */
internal class CacheFileSink(private val file: File) : ChannelFileSink {
    override fun open(): OutputStream {
        file.parentFile?.mkdirs()
        return FileOutputStream(file)
    }

    override fun commit(): String = file.absolutePath

    override fun discard() {
        file.delete()
        file.parentFile?.delete()
    }
}

/**
 * Channel file transfers (WOC2, see [ChannelFraming]): outgoing transfers with progress and ack,
 * incoming ones into the receive directory or a sender requested storage target.
 */
internal class ChannelTransfers(
    private val layer: DataLayer,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher,
    private val logger: Logger,
    private val storageSink: (ChannelStorage) -> ChannelFileSink?,
    private val receiveDirectory: () -> File,
    private val onEvent: (FileTransferEvent) -> Unit,
    private val onFile: (ReceivedFile) -> Unit,
    private val onStoredFile: (StoredFile) -> Unit,
    private val onError: (ConnectivityError) -> Unit,
    private val clock: () -> Long
) {
    /**
     * One channel transfer. Terminal exactly once: whichever of the copy loop, the channel
     * callback and [cancel] gets there first wins.
     */
    private class Transfer(val id: String, val channel: DataLayer.Channel, val outgoing: Boolean) {
        val finished = AtomicBoolean(false)
        val streams = CopyOnWriteArrayList<Closeable>()

        @Volatile var job: Job? = null
        @Volatile var bytes = 0L
        @Volatile var total: Long? = null

        /** Every announced byte is through, so a following close is not a failure. */
        @Volatile var allBytes = false

        /** Sender only: payload is out, waiting for the receiver's ack. */
        @Volatile var awaitingAck = false

        val progress: Double?
            get() = total?.let { if (it == 0L) 1.0 else bytes.toDouble() / it }

        fun closeStreams() {
            for (stream in streams) {
                try {
                    stream.close()
                } catch (_: Exception) {
                }
            }
        }
    }

    private val transfers = ConcurrentHashMap<String, Transfer>()
    private val byChannel = ConcurrentHashMap<String, Transfer>()

    /** Channels this side opens; their onChannelOpened must not start a receive. */
    private val outgoingKeys = ConcurrentHashMap.newKeySet<String>()

    private fun keyOf(nodeId: String, path: String) = "$nodeId|$path"

    private fun idInUse(id: String) = byChannel.values.any { !it.outgoing && it.id == id }

    /**
     * Opens a channel to [nodeId] and streams [file] in the background. Throws if the channel
     * cannot be opened; later failures end the transfer with [TransferState.FAILED].
     */
    suspend fun send(
        id: String,
        nodeId: String,
        file: File,
        path: String,
        storage: ChannelStorage,
        deleteAfter: Boolean
    ) {
        val key = keyOf(nodeId, path)
        outgoingKeys.add(key)
        val channel = try {
            layer.openChannel(nodeId, path)
        } catch (e: Exception) {
            outgoingKeys.remove(key)
            throw e
        }
        val transfer = Transfer(id, channel, outgoing = true)
        transfers[id] = transfer
        byChannel[key] = transfer
        transfer.job = scope.launch(io) {
            try {
                sendOver(transfer, file, storage)
            } finally {
                if (deleteAfter) file.delete()
            }
        }
    }

    /** Idempotent: an unknown or finished transfer is ignored. */
    suspend fun cancel(id: String) {
        val transfer = transfers[id] ?: return
        if (!finish(transfer, TransferState.CANCELLED)) return
        transfer.closeStreams()
        closeQuietly(transfer.channel, CHANNEL_APP_ERROR_CANCELLED)
        transfer.job?.cancel()
    }

    /** Ends every running transfer, e.g. when the owner goes away. */
    fun cancelAll(reason: String) {
        for (transfer in byChannel.values.filter { !it.outgoing }) {
            transfer.job?.cancel()
            transfer.closeStreams()
        }
        for (transfer in transfers.values.toList()) {
            transfer.job?.cancel()
            transfer.closeStreams()
            finish(transfer, TransferState.FAILED, reason)
        }
    }

    fun onChannelOpened(channel: DataLayer.Channel) {
        val key = keyOf(channel.nodeId, channel.path)
        if (!channel.path.startsWith(Protocol.FILE) || key in outgoingKeys) return
        val metadata = Protocol.fileMetadata(channel.path)
        if (metadata == null) {
            logger.warn("Rejecting channel ${channel.path}: no valid metadata")
            scope.launch { closeQuietly(channel, CHANNEL_APP_ERROR_FAILED) }
            return
        }
        // The id names the receive subdirectory: never trust it as a path segment.
        val id = (metadata[Protocol.KEY_ID] as? String)
            ?.takeIf { ChannelFraming.validateStorage("", it) == null && !idInUse(it) }
            ?: UUID.randomUUID().toString()
        val transfer = Transfer(id, channel, outgoing = false)
        byChannel[key] = transfer
        transfer.job = scope.launch(io) { receive(transfer, metadata) }
    }

    /**
     * Any half close of a channel that still has bytes outstanding is a failure, whatever the
     * close reason. A close after the last byte is the normal end and left to the copy loop.
     */
    fun onChannelClosed(channel: DataLayer.Channel, side: ChannelSide, closeReason: Int) {
        val transfer = byChannel[keyOf(channel.nodeId, channel.path)] ?: return
        val expected = if (transfer.outgoing) ChannelSide.OUTPUT else ChannelSide.INPUT
        if (side != ChannelSide.BOTH && side != expected) return
        if (transfer.allBytes) {
            // A full close while the sender waits for the ack means the ack never comes. Half
            // closes are ignored: the receiver half closes right after writing the ack.
            if (transfer.awaitingAck && side == ChannelSide.BOTH) transfer.closeStreams()
            return
        }
        transfer.closeStreams()
        transfer.job?.cancel()
        if (transfer.outgoing) {
            finish(
                transfer, TransferState.FAILED,
                "Channel closed after ${transfer.bytes} of ${transfer.total ?: -1} bytes " +
                    "(close reason $closeReason)"
            )
        } else {
            forget(transfer)
        }
    }

    /** Streams [file] and waits for the receiver's ack, so `completed` means it stored every byte. */
    private suspend fun sendOver(transfer: Transfer, file: File, storage: ChannelStorage) {
        var timeout: Job? = null
        try {
            val total = file.length()
            transfer.total = total
            val output = layer.channelOutput(transfer.channel)
            transfer.streams.add(output)
            ChannelFraming.writeHeader(output, ChannelHeader(total, storage))
            emit(transfer)
            val sent = FileInputStream(file).use { input ->
                ChannelFraming.copyPayload(input, output, total, progressReporter(transfer))
            }
            if (sent < total) throw IOException("Only $sent of $total bytes were sent")
            // Set before flush(): a small payload can be stored and acked before flush() returns,
            // and the receiver's closes must not be misread as a failure.
            transfer.allBytes = true
            transfer.awaitingAck = true
            timeout = scope.launch(io) {
                delay(CHANNEL_ACK_TIMEOUT_MS)
                transfer.closeStreams()
            }
            // The output stays open until the ack is in: closing it would half close the channel.
            output.flush()
            val input = layer.channelInput(transfer.channel)
            transfer.streams.add(input)
            val acked = ChannelFraming.readAck(input)
            timeout.cancel()
            transfer.awaitingAck = false
            transfer.closeStreams()
            // The ack decides; a failing close afterwards must not turn it around.
            closeQuietly(transfer.channel, 0)
            if (acked) {
                finish(transfer, TransferState.COMPLETED)
            } else {
                finish(transfer, TransferState.FAILED, "Receiver did not confirm that it stored the file")
            }
        } catch (e: Exception) {
            timeout?.cancel()
            transfer.closeStreams()
            closeQuietly(transfer.channel, CHANNEL_APP_ERROR_FAILED)
            finish(transfer, TransferState.FAILED, e.message ?: e.toString())
        }
    }

    /** Drains an incoming channel into its sink and acks it. Never throws. */
    private suspend fun receive(transfer: Transfer, metadata: Map<String, Any>) {
        val channel = transfer.channel
        val name = (metadata[Protocol.KEY_NAME] as? String)
            ?.takeIf { ChannelFraming.validateStorage("", it) == null } ?: transfer.id
        val outcome = try {
            val input = layer.channelInput(channel)
            transfer.streams.add(input)
            ChannelReceiver.receive(
                input = input,
                openAckOutput = {
                    runBlocking { layer.channelOutput(channel) }.also { transfer.streams.add(it) }
                },
                sinkFor = { header ->
                    if (header.storage == ChannelStorage.None) {
                        CacheFileSink(File(File(receiveDirectory(), transfer.id), name))
                    } else {
                        storageSink(header.storage)
                    }
                },
                onHeader = { header ->
                    transfer.total = header.payloadLength
                    transfer.allBytes = header.payloadLength == 0L
                },
                onProgress = { copied ->
                    transfer.bytes = copied
                    if (copied >= (transfer.total ?: Long.MAX_VALUE)) transfer.allBytes = true
                }
            )
        } catch (e: Exception) {
            ReceiveOutcome.Failed(e.message ?: e.toString())
        }
        // On success the sender closes the channel once it has read the ack.
        if (outcome is ReceiveOutcome.Failed) transfer.closeStreams()
        forget(transfer)
        val delivered = Protocol.inbound(metadata, channel.nodeId)
        when (outcome) {
            is ReceiveOutcome.Completed -> if (outcome.storage == ChannelStorage.None) {
                onFile(ReceivedFile(File(outcome.location), delivered))
            } else {
                onStoredFile(StoredFile(outcome.location, delivered))
            }
            is ReceiveOutcome.Failed -> {
                closeQuietly(channel, CHANNEL_APP_ERROR_FAILED)
                logger.warn("Receiving ${transfer.id} failed: ${outcome.reason}")
                onError(ConnectivityError("receiveFailed", outcome.reason, transfer.id))
            }
        }
    }

    private fun progressReporter(transfer: Transfer): (Long) -> Unit {
        var lastEmit = 0L
        return { copied ->
            transfer.bytes = copied
            val now = clock()
            if (now - lastEmit >= PROGRESS_INTERVAL_MS) {
                lastEmit = now
                emit(transfer)
            }
        }
    }

    private fun emit(transfer: Transfer) {
        if (!transfer.finished.get()) {
            onEvent(FileTransferEvent(transfer.id, TransferState.IN_PROGRESS, transfer.progress))
        }
    }

    /** Emits the terminal event once and forgets the transfer. Returns false if already finished. */
    private fun finish(transfer: Transfer, state: TransferState, error: String? = null): Boolean {
        if (!transfer.finished.compareAndSet(false, true)) return false
        forget(transfer)
        val progress = if (state == TransferState.COMPLETED) 1.0 else transfer.progress
        onEvent(FileTransferEvent(transfer.id, state, progress, error))
        return true
    }

    private fun forget(transfer: Transfer) {
        val key = keyOf(transfer.channel.nodeId, transfer.channel.path)
        transfers.remove(transfer.id)
        byChannel.remove(key)
        outgoingKeys.remove(key)
    }

    private suspend fun closeQuietly(channel: DataLayer.Channel, appErrorCode: Int) {
        try {
            layer.closeChannel(channel, appErrorCode)
        } catch (_: Exception) {
        }
    }
}
