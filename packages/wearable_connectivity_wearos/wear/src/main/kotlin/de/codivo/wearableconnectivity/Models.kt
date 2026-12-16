package de.codivo.wearableconnectivity

import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * A message from the counterpart app. [data] carries the sender node in `wc_node`.
 * If the sender waits for an answer ([expectsReply]), call [reply] once.
 */
class ReceivedMessage internal constructor(
    val data: Map<String, Any>,
    private val replyHandler: (suspend (Map<String, Any?>) -> Unit)?
) {
    private val replied = AtomicBoolean(false)

    val expectsReply: Boolean get() = replyHandler != null

    /** Throws [MessageException] if the reply cannot be delivered. */
    suspend fun reply(reply: Map<String, Any?>) {
        val handler = checkNotNull(replyHandler) { "The sender does not expect a reply" }
        check(replied.compareAndSet(false, true)) { "This message was already answered" }
        handler(reply)
    }

    override fun toString() = "ReceivedMessage(data=$data, expectsReply=$expectsReply)"
}

enum class TransferState { IN_PROGRESS, COMPLETED, FAILED, CANCELLED }

/** Progress and outcome of an outgoing file transfer; each transfer ends with one terminal event. */
data class FileTransferEvent(
    val id: String,
    val state: TransferState,
    /** Fraction 0..1, or null before the size is known. */
    val progress: Double?,
    val error: String? = null
) {
    val isTerminal: Boolean get() = state != TransferState.IN_PROGRESS
}

/** A received file in the receive directory, under the sender's file name. The app owns it. */
data class ReceivedFile(val file: File, val metadata: Map<String, Any>)

/** A received file the sender asked to store (see [ChannelStorage]); [uri] is its content uri. */
data class StoredFile(val uri: String, val metadata: Map<String, Any>)

/** A change of a data item on an app path (not the protocol's own paths). */
data class DataItemChange(
    val nodeId: String,
    val path: String,
    /** The item, or null if it was deleted or is not a JSON object. */
    val data: Map<String, Any>?,
    val deleted: Boolean
)

/** A data item on an app path. */
data class WearDataItem(val nodeId: String, val path: String, val data: Map<String, Any>)

/** A connected node; [isAppInstalled] = it advertises the protocol capability. */
data class WearDevice(val node: WearNode, val isAppInstalled: Boolean)

data class CapabilityChange(val name: String, val nodes: List<WearNode>)

/** A failure without an awaiting caller, e.g. a send to one of several nodes. */
data class ConnectivityError(val code: String, val message: String, val transferId: String? = null)

/** A message could not be delivered or no reply came in time. */
class MessageException(val code: String, message: String, cause: Throwable? = null) :
    Exception(message, cause) {
    companion object {
        const val NOT_REACHABLE = "notReachable"
        const val TIMEOUT = "timeout"
    }
}
