package de.codivo.wearableconnectivity

import java.io.InputStream
import java.io.OutputStream

/** A device in the Wear OS network. */
data class WearNode(val id: String, val displayName: String, val isNearby: Boolean)

/** A data item as stored by the Data Layer; [nodeId] is the node that put it. */
class DataLayerItem(val nodeId: String, val path: String, val data: ByteArray)

/** A Data Layer call failed. [code] is the Play Services status name, e.g. `TARGET_NODE_NOT_CONNECTED`. */
class DataLayerException(val code: String, message: String, cause: Throwable? = null) :
    Exception(message, cause)

/** Which side of a channel was closed. */
internal enum class ChannelSide { INPUT, OUTPUT, BOTH }

/**
 * The Wearable Data Layer as the protocol needs it. Implemented by [PlayServicesDataLayer]; tests
 * use a fake. Calls throw [DataLayerException] on a Data Layer failure.
 */
internal interface DataLayer {
    /** An open channel. Identified by node and path, which are unique per transfer. */
    interface Channel {
        val nodeId: String
        val path: String
    }

    /** Callbacks of [start]; called on any thread. */
    interface Listener {
        fun onMessage(nodeId: String, path: String, data: ByteArray)
        fun onDataChanged(item: DataLayerItem)
        fun onDataDeleted(nodeId: String, path: String)
        fun onCapabilityChanged(name: String, nodes: List<WearNode>)
        fun onChannelOpened(channel: Channel)
        fun onChannelClosed(channel: Channel, side: ChannelSide, closeReason: Int, appErrorCode: Int)
    }

    /** Registers [listener] for messages, data, channels and [Protocol.CAPABILITY] changes. Called once. */
    suspend fun start(listener: Listener)

    /** Unregisters everything [start] and [watchCapability] registered. */
    fun stop()

    suspend fun localNode(): WearNode
    suspend fun connectedNodes(): List<WearNode>
    suspend fun capableNodes(capability: String, reachableOnly: Boolean): List<WearNode>

    /** Advertising a capability twice is a success. */
    suspend fun addLocalCapability(name: String)
    suspend fun removeLocalCapability(name: String)

    /** Reports changes of [name] to the started listener. */
    suspend fun watchCapability(name: String)

    suspend fun sendMessage(nodeId: String, path: String, data: ByteArray)

    /**
     * Opens [uri] (`ACTION_VIEW`, `CATEGORY_BROWSABLE`) on the connected node [nodeId]. Returns once
     * the request was sent; `TARGET_NODE_NOT_CONNECTED` if the node is not connected.
     */
    suspend fun startRemoteActivity(nodeId: String, uri: String)

    /** Puts an urgent data item on the local node. */
    suspend fun putDataItem(path: String, data: ByteArray)

    /** Data items of all nodes whose path starts with [pathPrefix]. */
    suspend fun dataItems(pathPrefix: String): List<DataLayerItem>

    /** Deletes the item [path] put by [nodeId]. */
    suspend fun deleteDataItem(nodeId: String, path: String)

    /** Deletes the items of all nodes whose path starts with [pathPrefix]. Returns the count. */
    suspend fun deleteDataItems(pathPrefix: String): Int

    suspend fun openChannel(nodeId: String, path: String): Channel
    suspend fun channelInput(channel: Channel): InputStream
    suspend fun channelOutput(channel: Channel): OutputStream
    suspend fun closeChannel(channel: Channel, appErrorCode: Int = 0)
}

/** Logging seam, so the protocol layer runs on the JVM. */
internal interface Logger {
    fun debug(message: String)
    fun warn(message: String, error: Throwable? = null)

    object None : Logger {
        override fun debug(message: String) {}
        override fun warn(message: String, error: Throwable?) {}
    }
}
