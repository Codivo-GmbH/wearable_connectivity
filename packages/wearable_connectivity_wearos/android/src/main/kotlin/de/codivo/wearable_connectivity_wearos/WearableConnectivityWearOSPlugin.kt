package de.codivo.wearable_connectivity_wearos

import de.codivo.wearableconnectivity.ChannelStorage
import de.codivo.wearableconnectivity.DataLayerException
import de.codivo.wearableconnectivity.MessageException
import de.codivo.wearableconnectivity.ReceivedMessage
import de.codivo.wearableconnectivity.TransferState
import de.codivo.wearableconnectivity.WearNode
import de.codivo.wearableconnectivity.WearableConnectivity
import de.codivo.wearableconnectivity.create
import io.flutter.embedding.engine.plugins.FlutterPlugin
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration.Companion.milliseconds

/** Pigeon adapter onto the Kotlin core (`de.codivo.wearableconnectivity`), one core per engine. */
class WearableConnectivityWearOSPlugin : FlutterPlugin, WearHostApi {
    private lateinit var core: WearableConnectivity
    private lateinit var events: WearEventsApi
    private lateinit var scope: CoroutineScope

    // shortcut: unanswered messages stay until the engine detaches; the contract asks Dart to answer each one.
    private val pendingReplies = ConcurrentHashMap<String, ReceivedMessage>()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        core = WearableConnectivity.create(binding.applicationContext)
        events = WearEventsApi(binding.binaryMessenger)
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
        WearHostApi.setUp(binding.binaryMessenger, this)
        forward(core.reachability) { events.reachabilityChanged(it) {} }
        forward(core.messages) { message ->
            val replyId = if (message.expectsReply) UUID.randomUUID().toString() else null
            replyId?.let { pendingReplies[it] = message }
            events.messageReceived(message.data, replyId) {}
        }
        forward(core.applicationContexts) { events.applicationContextReceived(it) {} }
        forward(core.userInfos) { events.userInfoReceived(it) {} }
        forward(core.fileTransfers) {
            events.fileTransfer(it.id, it.state.toMessage(), it.progress, it.error) {}
        }
        // Typed objects included: the app-facing Dart package filters them.
        forward(core.allFiles) { events.fileReceived(it.file.absolutePath, it.metadata) {} }
        forward(core.storedFiles) { events.storedFileReceived(it.uri, it.metadata) {} }
        forward(core.capabilityChanges) { change ->
            events.capabilityChanged(change.name, change.nodes.map { it.toMessage() }) {}
        }
        forward(core.dataChanges) { events.dataChanged(it.nodeId, it.path, it.data, it.deleted) {} }
        forward(core.errors) { events.error(it.code, it.message, it.transferId) {} }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        WearHostApi.setUp(binding.binaryMessenger, null)
        scope.cancel()
        core.close()
        pendingReplies.clear()
    }

    private fun <T> forward(flow: Flow<T>, send: (T) -> Unit) {
        scope.launch { flow.collect(send) }
    }

    override suspend fun isSupported() = guard { core.isSupported() }

    override suspend fun activate() = guard { core.activate() }

    override suspend fun isReachable() = guard { core.isReachable() }

    override suspend fun devices() = guard {
        core.devices().map { it.node.toMessage(isAppInstalled = it.isAppInstalled) }
    }

    override suspend fun sendMessage(message: Map<String, Any?>, nodeId: String?) =
        guard { core.sendMessage(message, nodeId) }

    override suspend fun sendMessageWithReply(message: Map<String, Any?>, timeoutMs: Long, nodeId: String?) = guard {
        core.sendMessageWithReply(message, timeoutMs.milliseconds, nodeId)
    }

    override suspend fun replyMessage(replyId: String, reply: Map<String, Any?>) = guard {
        val message = pendingReplies.remove(replyId)
            ?: throw IllegalStateException("No message waits for reply $replyId")
        message.reply(reply)
    }

    override suspend fun applicationContext() = guard { core.applicationContext() }

    override suspend fun receivedApplicationContext() = guard { core.receivedApplicationContext() }

    override suspend fun updateApplicationContext(context: Map<String, Any?>) =
        guard { core.updateApplicationContext(context) }

    override suspend fun transferUserInfo(userInfo: Map<String, Any?>, nodeId: String?) =
        guard { core.transferUserInfo(userInfo, nodeId) }

    override suspend fun transferFile(
        path: String,
        metadata: Map<String, Any?>,
        storage: WearFileStorageMessage?,
        nodeId: String?
    ) = guard {
        core.transferFile(
            File(path),
            metadata,
            storage?.let { ChannelStorage.Downloads(it.relativePath, it.fileName) } ?: ChannelStorage.None,
            nodeId
        )
    }

    override suspend fun cancelFileTransfer(id: String) = guard { core.cancelFileTransfer(id) }

    override suspend fun connectedNodes() = guard { core.connectedNodes().map { it.toMessage() } }

    override suspend fun localNode() = guard { core.localNode().toMessage() }

    override suspend fun addLocalCapability(name: String) = guard { core.addLocalCapability(name) }

    override suspend fun removeLocalCapability(name: String) = guard { core.removeLocalCapability(name) }

    override suspend fun capableNodes(name: String) = guard { core.capableNodes(name).map { it.toMessage() } }

    override suspend fun watchCapability(name: String) = guard { core.watchCapability(name) }

    override suspend fun putDataItem(path: String, data: Map<String, Any?>) = guard { core.putDataItem(path, data) }

    override suspend fun dataItems(path: String) = guard {
        core.dataItems(path).map { WearDataItemMessage(it.nodeId, it.path, it.data) }
    }

    override suspend fun deleteDataItems(path: String) = guard { core.deleteDataItems(path).toLong() }

    override suspend fun setReceiveDirectory(path: String) = guard {
        val directory = File(path)
        require(directory.isDirectory || directory.mkdirs()) { "Cannot use $path as receive directory" }
        core.receiveDirectory = directory
    }

    override suspend fun startRemoteActivity(nodeId: String, uri: String) =
        guard { core.startRemoteActivity(nodeId, uri) }

    override suspend fun openAppStoreOnWatch(nodeId: String) = guard { core.openAppStoreOnWatch(nodeId) }

    /** Maps core failures to the error codes of the Pigeon contract. */
    private suspend fun <T> guard(block: suspend () -> T): T = try {
        block()
    } catch (e: MessageException) {
        throw FlutterError(e.code, e.message)
    } catch (e: DataLayerException) {
        throw FlutterError(e.code, e.message)
    } catch (e: IllegalArgumentException) {
        throw FlutterError("invalidArgument", e.message)
    } catch (e: CancellationException) {
        throw e
    } catch (e: IllegalStateException) {
        // E.g. a reply to a message that was already answered.
        throw FlutterError("invalidState", e.message)
    }

    private fun WearNode.toMessage(isAppInstalled: Boolean? = null) =
        WearNodeMessage(id, displayName, isNearby, isAppInstalled)

    private fun TransferState.toMessage() = when (this) {
        TransferState.IN_PROGRESS -> TransferStateMessage.IN_PROGRESS
        TransferState.COMPLETED -> TransferStateMessage.COMPLETED
        TransferState.FAILED -> TransferStateMessage.FAILED
        TransferState.CANCELLED -> TransferStateMessage.CANCELLED
    }
}
