package de.codivo.wearableconnectivity

import java.io.InputStream
import java.io.OutputStream

/** Destination of one incoming payload. */
internal interface ChannelFileSink {
    fun open(): OutputStream

    /** Makes the received file final. Returns its file path or content uri. */
    fun commit(): String

    /** Removes everything written so far. Never called after [commit]. */
    fun discard()
}

internal sealed class ReceiveOutcome {
    /**
     * [location] is the sink's file path or content uri, [storage] the target the sender asked for.
     * [ackDelivered] is false when the sender was already gone; the file is kept either way.
     */
    data class Completed(
        val location: String,
        val storage: ChannelStorage,
        val ackDelivered: Boolean
    ) : ReceiveOutcome()
    data class Failed(val reason: String) : ReceiveOutcome()
}

/**
 * Receives one framed payload (see [ChannelFraming]) into a sink and acks it. Blocking, never throws.
 * Shared by [WearableConnectivity] and [HeadlessChannelReceiverService], so both behave identically.
 *
 * On failure the caller should close the channel with an app error code. On success it must not:
 * the sender closes the channel once it has read the ack.
 */
internal object ChannelReceiver {
    fun receive(
        input: InputStream,
        openAckOutput: () -> OutputStream,
        sinkFor: (ChannelHeader) -> ChannelFileSink?,
        onHeader: (ChannelHeader) -> Unit = {},
        onProgress: (Long) -> Unit = {}
    ): ReceiveOutcome {
        var sink: ChannelFileSink? = null
        val header: ChannelHeader
        val location: String
        try {
            header = ChannelFraming.readHeader(input)
            onHeader(header)
            sink = sinkFor(header)
            if (sink == null) {
                sendAck(openAckOutput, persisted = false)
                return ReceiveOutcome.Failed("Receiver does not accept this transfer")
            }
            val copied = sink.open().use { output ->
                ChannelFraming.copyPayload(input, output, header.payloadLength, onProgress)
                    .also { output.flush() }
            }
            if (copied < header.payloadLength) {
                sink.discard()
                sendAck(openAckOutput, persisted = false)
                return ReceiveOutcome.Failed(
                    "Channel closed after $copied of ${header.payloadLength} bytes"
                )
            }
            location = sink.commit()
        } catch (e: Exception) {
            sink?.discard()
            sendAck(openAckOutput, persisted = false)
            return ReceiveOutcome.Failed(e.message ?: e.toString())
        }
        //Committed: from here on the file stays, even if the sender cannot be told anymore.
        return ReceiveOutcome.Completed(
            location,
            header.storage,
            sendAck(openAckOutput, persisted = true)
        )
    }

    private fun sendAck(openAckOutput: () -> OutputStream, persisted: Boolean): Boolean = try {
        openAckOutput().use { ChannelFraming.writeAck(it, persisted) }
        true
    } catch (_: Exception) {
        false
    }
}
