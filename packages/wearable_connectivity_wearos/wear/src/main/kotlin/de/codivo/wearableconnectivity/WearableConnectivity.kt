package de.codivo.wearableconnectivity

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeout
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds

/**
 * The wearable_connectivity protocol on the Wearable Data Layer, for the phone and the watch.
 * The Flutter plugin and native Wear OS apps share it, so both ends speak the same wire format
 * (see packages/wearable_connectivity/README.md, "Wire protocol").
 *
 * Create one instance per process with `WearableConnectivity.create(context)`, collect the flows
 * you need, then call [activate]. Flows do not buffer: events without a collector are dropped.
 * Every send goes to one node: the given `nodeId`, or else the first reachable node with the app,
 * nearby nodes first (user info: else any node with the app).
 *
 * [devices], [connectedNodes], [capableNodes], [startRemoteActivity] and [openAppStoreOnWatch] work
 * without [activate] and register nothing on the Data Layer.
 */
class WearableConnectivity internal constructor(
    private val layer: DataLayer,
    storageSink: (ChannelStorage) -> ChannelFileSink?,
    /** Where received files without a storage target are written, one subdirectory per transfer. */
    @Volatile var receiveDirectory: File,
    /** This app's applicationId; the store page [openAppStoreOnWatch] opens. */
    private val packageName: String,
    private val logger: Logger = Logger.None,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
    private val newId: () -> String = { UUID.randomUUID().toString() },
    private val clock: () -> Long = System::currentTimeMillis,
    private val remoteActivityTimeout: Duration = 10.seconds
) {
    companion object;

    private fun <T> events() = MutableSharedFlow<T>(extraBufferCapacity = 256)

    private val _reachability = events<Boolean>()
    private val _messages = events<ReceivedMessage>()
    private val _contexts = events<Map<String, Any>>()
    private val _userInfos = events<Map<String, Any>>()
    private val _fileTransfers = events<FileTransferEvent>()
    private val _files = events<ReceivedFile>()
    private val _storedFiles = events<StoredFile>()
    private val _capabilities = events<CapabilityChange>()
    private val _dataChanges = events<DataItemChange>()
    private val _errors = events<ConnectivityError>()

    /** Emits when [isReachable] changes. */
    val reachability: Flow<Boolean> = _reachability
    val messages: Flow<ReceivedMessage> = _messages

    /** Received application contexts, with the sender node in `wc_node`. */
    val applicationContexts: Flow<Map<String, Any>> = _contexts

    /** Received user info, each delivered once, with the sender node in `wc_node`. */
    val userInfos: Flow<Map<String, Any>> = _userInfos
    val fileTransfers: Flow<FileTransferEvent> = _fileTransfers

    /** Received files, typed objects excluded (see `objects`). The app owns the file. */
    val files: Flow<ReceivedFile> = _files.filter { Protocol.KEY_OBJECT_TYPE !in it.metadata }

    /** Every received file, typed objects included (for the Flutter plugin). */
    internal val allFiles: Flow<ReceivedFile> = _files

    /** Received files stored where the sender asked ([ChannelStorage.Downloads]). */
    val storedFiles: Flow<StoredFile> = _storedFiles

    /** Changes of capabilities registered with [watchCapability] (and the protocol's own). */
    val capabilityChanges: Flow<CapabilityChange> = _capabilities

    /** Changes of data items on app paths. */
    val dataChanges: Flow<DataItemChange> = _dataChanges

    /** Failures without an awaiting caller. */
    val errors: Flow<ConnectivityError> = _errors

    private val activation = Mutex()
    private var started = false
    @Volatile private var active = false
    @Volatile private var localId: String? = null
    @Volatile private var reachable: Boolean? = null
    private val replies = ConcurrentHashMap<String, CompletableDeferred<Map<String, Any>>>()
    private val deliveredUserInfos = ConcurrentHashMap.newKeySet<String>()
    private val contextLock = Any()
    private var newestContextTime = Long.MIN_VALUE

    private val transfers = ChannelTransfers(
        layer = layer,
        scope = scope,
        io = io,
        logger = logger,
        storageSink = storageSink,
        receiveDirectory = { receiveDirectory },
        onEvent = { _fileTransfers.tryEmit(it) },
        onFile = { _files.tryEmit(it) },
        onStoredFile = { _storedFiles.tryEmit(it) },
        onError = { _errors.tryEmit(it) },
        clock = clock
    )

    private val listener = object : DataLayer.Listener {
        override fun onMessage(nodeId: String, path: String, data: ByteArray) =
            handleMessage(nodeId, path, data)

        override fun onDataChanged(item: DataLayerItem) {
            scope.launch { handleDataChanged(item) }
        }

        override fun onDataDeleted(nodeId: String, path: String) {
            if (!path.startsWith(Protocol.ROOT)) {
                _dataChanges.tryEmit(DataItemChange(nodeId, path, null, deleted = true))
            }
        }

        override fun onCapabilityChanged(name: String, nodes: List<WearNode>) {
            _capabilities.tryEmit(CapabilityChange(name, nodes))
            // The event's node set can be empty while a node is reachable: re-query instead.
            if (name == Protocol.CAPABILITY) scope.launch { refreshReachability() }
        }

        override fun onChannelOpened(channel: DataLayer.Channel) = transfers.onChannelOpened(channel)

        override fun onChannelClosed(
            channel: DataLayer.Channel,
            side: ChannelSide,
            closeReason: Int,
            appErrorCode: Int
        ) = transfers.onChannelClosed(channel, side, closeReason)
    }

    // ---- Session ----

    /**
     * Registers the listeners and advertises the protocol capability. Idempotent. The first
     * successful call delivers pending user info and emits an existing received application
     * context once.
     */
    suspend fun activate() {
        activation.withLock {
            if (active) return
            localId()
            if (!started) {
                layer.start(listener)
                started = true
            }
            layer.addLocalCapability(Protocol.CAPABILITY)
            refreshReachability()
            for (item in layer.dataItems(Protocol.USER_INFO)) handleUserInfo(item)
            // Set last, so a failed catch-up is retried by the next call.
            active = true
        }
        newestReceivedContext()?.let { (nodeId, map) ->
            // Skip it if the listener already delivered it (or a newer one).
            synchronized(contextLock) {
                if (timeOf(map) <= newestContextTime) return
                newestContextTime = timeOf(map)
            }
            _contexts.tryEmit(Protocol.inbound(map, nodeId))
        }
    }

    /** Unregisters the listeners, fails running transfers and stops the instance for good. */
    fun close() {
        transfers.cancelAll("Connectivity was closed")
        if (started) layer.stop()
        scope.cancel()
    }

    /** Whether this device has a working Data Layer (Play Services with the Wear OS API). */
    suspend fun isSupported(): Boolean = try {
        layer.localNode()
        true
    } catch (e: Exception) {
        logger.warn("Data Layer is not available", e)
        false
    }

    /** Whether a node that has the app is reachable now (it need not be running). */
    suspend fun isReachable(): Boolean = reachableNodes().isNotEmpty()

    /**
     * Connected nodes, with whether each has the app (advertises the protocol capability, also
     * while the app is not running). Needs no [activate].
     */
    suspend fun devices(): List<WearDevice> {
        val capable = layer.capableNodes(Protocol.CAPABILITY, reachableOnly = false).map { it.id }.toSet()
        val local = localId()
        return layer.connectedNodes().filter { it.id != local }.map { WearDevice(it, it.id in capable) }
    }

    // ---- Remote activities ----

    /**
     * Opens [uri] (`ACTION_VIEW`, `CATEGORY_BROWSABLE`) on the connected node [nodeId], e.g. a store
     * page. Meant for the phone side: on a watch the activity opens on the phone (newer Wear OS
     * versions ignore [nodeId] there). Needs no [activate].
     *
     * Returns once the request was sent; that does not mean the activity opened or anything was
     * installed. Throws [MessageException]: [MessageException.NOT_REACHABLE] (node not connected),
     * `remoteActivityFailed` (the watch rejected it), [MessageException.TIMEOUT] (no answer within
     * 10 s; the request may still have arrived), `unsupported` (no Wear OS Data Layer) or another
     * Play Services status name.
     */
    suspend fun startRemoteActivity(nodeId: String, uri: String) {
        try {
            withTimeout(remoteActivityTimeout) { layer.startRemoteActivity(nodeId, uri) }
        } catch (_: TimeoutCancellationException) {
            throw MessageException(MessageException.TIMEOUT, "No answer from $nodeId within $remoteActivityTimeout")
        } catch (e: DataLayerException) {
            if (e.code == "TARGET_NODE_NOT_CONNECTED") {
                throw MessageException(MessageException.NOT_REACHABLE, "Node $nodeId is not connected", e)
            }
            throw e.toMessageException()
        }
    }

    /** Opens this app's store page (`market://details?id=<applicationId>`) on [nodeId], see [startRemoteActivity]. */
    suspend fun openAppStoreOnWatch(nodeId: String) = startRemoteActivity(nodeId, "market://details?id=$packageName")

    // ---- Messages ----

    /**
     * Sends [message] to the reachable node [nodeId] (one of [devices]), or without it to the first
     * reachable node with the app, nearby first. Throws [MessageException]
     * ([MessageException.NOT_REACHABLE] if that node is not reachable or has no app).
     */
    suspend fun sendMessage(message: Map<String, Any?>, nodeId: String? = null) {
        send(Protocol.MESSAGE, JsonCodec.encode(message), nodeId)
    }

    /** Like [sendMessage], completes with the reply. Throws [MessageException] on [timeout]. */
    suspend fun sendMessageWithReply(
        message: Map<String, Any?>,
        timeout: Duration = 10.seconds,
        nodeId: String? = null
    ): Map<String, Any> {
        val body = JsonCodec.encode(message)
        val id = newId()
        val reply = CompletableDeferred<Map<String, Any>>()
        replies[id] = reply
        try {
            send("${Protocol.MESSAGE}/$id", body, nodeId)
            return withTimeout(timeout) { reply.await() }
        } catch (_: TimeoutCancellationException) {
            throw MessageException(MessageException.TIMEOUT, "No reply within $timeout")
        } finally {
            replies.remove(id)
        }
    }

    private suspend fun send(path: String, body: ByteArray, nodeId: String?) {
        val node = pick(reachableNodes(), nodeId)
        try {
            layer.sendMessage(node.id, path, body)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw e.toMessageException()
        }
    }

    private fun handleMessage(nodeId: String, path: String, data: ByteArray) {
        val map = try {
            JsonCodec.decode(data)
        } catch (e: IllegalArgumentException) {
            if (path.startsWith(Protocol.ROOT)) logger.warn("Dropping invalid message on $path", e)
            return
        }
        val delivered = Protocol.inbound(map, nodeId)
        when {
            path == Protocol.MESSAGE -> _messages.tryEmit(ReceivedMessage(delivered, null))
            path.startsWith("${Protocol.MESSAGE}/") -> {
                val id = path.substringAfterLast('/')
                _messages.tryEmit(ReceivedMessage(delivered) { reply ->
                    val body = JsonCodec.encode(reply)
                    try {
                        layer.sendMessage(nodeId, Protocol.REPLY + id, body)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        throw e.toMessageException()
                    }
                })
            }
            // A late or repeated reply finds no waiter.
            path.startsWith(Protocol.REPLY) -> replies[path.removePrefix(Protocol.REPLY)]?.complete(delivered)
        }
    }

    // ---- Application context ----

    /** The context this side sent last, empty if none. */
    suspend fun applicationContext(): Map<String, Any> {
        val local = localId()
        val own = layer.dataItems(Protocol.CONTEXT).firstOrNull { it.nodeId == local && it.path == Protocol.CONTEXT }
            ?: return emptyMap()
        return decodeOrNull(own)?.minus(Protocol.KEY_TIME) ?: emptyMap()
    }

    /** The newest context received from another node (by sender clock), empty if none. */
    suspend fun receivedApplicationContext(): Map<String, Any> =
        newestReceivedContext()?.let { (nodeId, map) -> Protocol.inbound(map, nodeId) } ?: emptyMap()

    /** Sender node and raw map of the newest context of another node. */
    private suspend fun newestReceivedContext(): Pair<String, Map<String, Any>>? {
        val local = localId()
        return layer.dataItems(Protocol.CONTEXT)
            .filter { it.nodeId != local && it.path == Protocol.CONTEXT }
            .mapNotNull { item -> decodeOrNull(item)?.let { item.nodeId to it } }
            .maxByOrNull { (_, map) -> timeOf(map) }
    }

    /** Replaces this side's context; every node keeps only the latest one. */
    suspend fun updateApplicationContext(context: Map<String, Any?>) {
        layer.putDataItem(Protocol.CONTEXT, JsonCodec.encode(context + (Protocol.KEY_TIME to clock())))
    }

    private fun handleContext(item: DataLayerItem) {
        val map = decodeOrNull(item) ?: return
        val time = timeOf(map)
        synchronized(contextLock) {
            // Several nodes: the context with the newest sender clock wins.
            if (time <= newestContextTime) return
            newestContextTime = time
        }
        _contexts.tryEmit(Protocol.inbound(map, item.nodeId))
    }

    private fun timeOf(map: Map<String, Any>) = (map[Protocol.KEY_TIME] as? Number)?.toLong() ?: 0L

    // ---- User info ----

    /**
     * Queues [userInfo] for node [nodeId], which must have the app but need not be connected (an id
     * seen earlier, e.g. `wc_node`, also works; [devices] lists connected nodes only); it receives
     * it once. Without [nodeId]: the first reachable node with the app (nearby first),
     * else any node with the app. Returns the transfer id. Throws
     * [MessageException.NOT_REACHABLE] if there is no such node.
     */
    suspend fun transferUserInfo(userInfo: Map<String, Any?>, nodeId: String? = null): String {
        val id = newId()
        val body = JsonCodec.encode(userInfo + (Protocol.KEY_ID to id))
        val target = if (nodeId == null) pick(reachableNodes().ifEmpty { appNodes(reachableOnly = false) }, null)
        else pick(appNodes(reachableOnly = false), nodeId)
        layer.putDataItem("${Protocol.USER_INFO}$id/${target.id}", body)
        return id
    }

    /** Delivers a user info item addressed to this node once, then deletes it. */
    private suspend fun handleUserInfo(item: DataLayerItem) {
        val (id, target) = item.path.removePrefix(Protocol.USER_INFO).split('/').takeIf { it.size == 2 }
            ?: return
        if (target != localId() || item.nodeId == target) return
        if (deliveredUserInfos.add(id)) {
            decodeOrNull(item)?.let { _userInfos.tryEmit(Protocol.inbound(it, item.nodeId)) }
        }
        try {
            layer.deleteDataItem(item.nodeId, item.path)
        } catch (e: Exception) {
            logger.warn("Deleting user info $id failed", e)
        }
    }

    // ---- Files ----

    /**
     * Sends [file] with [metadata] to node [nodeId] if it is reachable and has the app, or without
     * it to the first reachable node with the app (nearby nodes first).
     * Returns the transfer id used in [fileTransfers]; `completed` means the receiver stored it.
     * [storage] asks the receiver to store it there, also while its app is not running (needs
     * [HeadlessChannelReceiverService]). Throws [IllegalArgumentException] if the file is
     * missing or the metadata is too large, [MessageException] if no node is reachable or the
     * channel cannot be opened.
     */
    suspend fun transferFile(
        file: File,
        metadata: Map<String, Any?> = emptyMap(),
        storage: ChannelStorage = ChannelStorage.None,
        nodeId: String? = null
    ): String = transferFile(file, metadata, storage, nodeId, deleteAfter = false)

    internal suspend fun transferFile(
        file: File,
        metadata: Map<String, Any?>,
        storage: ChannelStorage,
        nodeId: String?,
        deleteAfter: Boolean
    ): String {
        require(file.isFile) { "File does not exist: ${file.path}" }
        if (storage is ChannelStorage.Downloads) {
            ChannelFraming.validateStorage(storage.relativePath, storage.fileName)?.let {
                throw IllegalArgumentException(it)
            }
        }
        val id = newId()
        val path = Protocol.filePath(id, metadata + mapOf(Protocol.KEY_ID to id, Protocol.KEY_NAME to file.name))
        val node = pick(reachableNodes(), nodeId)
        try {
            transfers.send(id, node.id, file, path, storage, deleteAfter)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw e.toMessageException()
        }
        return id
    }

    /** Cancels an outgoing transfer; it ends with [TransferState.CANCELLED]. Idempotent. */
    suspend fun cancelFileTransfer(id: String) = transfers.cancel(id)

    // ---- Wear OS only ----

    suspend fun localNode(): WearNode = layer.localNode()

    suspend fun connectedNodes(): List<WearNode> = layer.connectedNodes()

    /** Advertises an app capability (the protocol's own is added by [activate]). */
    suspend fun addLocalCapability(name: String) = layer.addLocalCapability(name)

    suspend fun removeLocalCapability(name: String) = layer.removeLocalCapability(name)

    /** Reachable nodes advertising [name]. */
    suspend fun capableNodes(name: String): List<WearNode> = layer.capableNodes(name, reachableOnly = true)

    /** Reports changes of [name] on [capabilityChanges]. Needs [activate]. */
    suspend fun watchCapability(name: String) = layer.watchCapability(name)

    /** Puts [data] as a data item on an app path (not under `/wearable_connectivity`). */
    suspend fun putDataItem(path: String, data: Map<String, Any?>) {
        requireAppPath(path)
        layer.putDataItem(path, JsonCodec.encode(data))
    }

    /** Data items of all nodes whose path starts with [path]; items that are not JSON are skipped. */
    suspend fun dataItems(path: String): List<WearDataItem> {
        requireAppPath(path)
        return layer.dataItems(path).mapNotNull { item ->
            decodeOrNull(item)?.let { WearDataItem(item.nodeId, item.path, it) }
        }
    }

    /** Deletes the data items of all nodes whose path starts with [path]. Returns the count. */
    suspend fun deleteDataItems(path: String): Int {
        requireAppPath(path)
        return layer.deleteDataItems(path)
    }

    private fun requireAppPath(path: String) {
        require(path.startsWith("/") && !path.startsWith(Protocol.ROOT)) {
            "Data item paths start with '/' and must not use ${Protocol.ROOT}"
        }
    }

    // ---- Internals ----

    internal fun reportError(error: ConnectivityError) {
        _errors.tryEmit(error)
    }

    private suspend fun handleDataChanged(item: DataLayerItem) {
        when {
            item.path == Protocol.CONTEXT -> if (item.nodeId != localId()) handleContext(item)
            item.path.startsWith(Protocol.USER_INFO) -> handleUserInfo(item)
            !item.path.startsWith(Protocol.ROOT) ->
                _dataChanges.tryEmit(DataItemChange(item.nodeId, item.path, decodeOrNull(item), deleted = false))
        }
    }

    private suspend fun refreshReachability() {
        val now = try {
            isReachable()
        } catch (e: Exception) {
            logger.warn("Reachability query failed", e)
            return
        }
        if (reachable != now) {
            reachable = now
            _reachability.tryEmit(now)
        }
    }

    private suspend fun reachableNodes() = appNodes(reachableOnly = true)

    /** Other nodes advertising the protocol capability. */
    private suspend fun appNodes(reachableOnly: Boolean): List<WearNode> {
        val local = localId()
        return layer.capableNodes(Protocol.CAPABILITY, reachableOnly).filter { it.id != local }
    }

    /** [nodeId] from [nodes], or without it the first nearby one (the first one if none is nearby). */
    private fun pick(nodes: List<WearNode>, nodeId: String?): WearNode =
        (if (nodeId == null) nodes.maxByOrNull { it.isNearby } else nodes.firstOrNull { it.id == nodeId })
            ?: throw MessageException(
                MessageException.NOT_REACHABLE,
                if (nodeId == null) "No node with the app is available" else "Node $nodeId is not reachable or has no app"
            )

    private suspend fun localId(): String = localId ?: layer.localNode().id.also { localId = it }

    private fun decodeOrNull(item: DataLayerItem): Map<String, Any>? = try {
        JsonCodec.decode(item.data)
    } catch (e: IllegalArgumentException) {
        logger.warn("Ignoring data item ${item.path}: not a JSON object", e)
        null
    }

    private fun codeOf(error: Throwable) = when (error) {
        is DataLayerException -> error.code
        is MessageException -> error.code
        else -> "failed"
    }

    private fun Throwable.toMessageException() =
        this as? MessageException ?: MessageException(codeOf(this), message ?: toString(), this)
}
