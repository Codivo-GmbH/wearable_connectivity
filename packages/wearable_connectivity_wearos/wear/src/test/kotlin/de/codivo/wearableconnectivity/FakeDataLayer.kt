package de.codivo.wearableconnectivity

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.awaitCancellation

/** In-memory Data Layer network: every [FakeDataLayer] is one node. */
internal class FakeNetwork {
    val nodes = ConcurrentHashMap<String, FakeDataLayer>()

    /** Data items by (owner node, path). */
    val items = ConcurrentHashMap<Pair<String, String>, ByteArray>()

    fun node(id: String, capable: Boolean = true): FakeDataLayer =
        FakeDataLayer(id, this).also {
            if (capable) it.capabilities.add(Protocol.CAPABILITY)
            nodes[id] = it
        }

    /** A started instance on [layer] with a temp receive directory. */
    fun connectivity(
        layer: FakeDataLayer,
        storageSink: (ChannelStorage) -> ChannelFileSink? = { null },
        clock: () -> Long = System::currentTimeMillis,
        remoteActivityTimeout: Duration = 10.seconds
    ) = WearableConnectivity(
        layer = layer,
        storageSink = storageSink,
        receiveDirectory = Files.createTempDirectory("receive").toFile(),
        packageName = "com.example.app",
        clock = clock,
        remoteActivityTimeout = remoteActivityTimeout
    )

    fun putItem(owner: String, path: String, data: ByteArray) {
        items[owner to path] = data
        nodes.values.forEach { it.listener?.onDataChanged(DataLayerItem(owner, path, data)) }
    }

    fun deleteItem(owner: String, path: String) {
        if (items.remove(owner to path) != null) {
            nodes.values.forEach { it.listener?.onDataDeleted(owner, path) }
        }
    }
}

internal class FakeDataLayer(val id: String, private val network: FakeNetwork) : DataLayer {
    @Volatile var listener: DataLayer.Listener? = null
    val capabilities: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Whether other nodes can reach this one. */
    @Volatile var reachable = true

    /** Whether capability queries with `reachableOnly` report this node (while it is [reachable]). */
    @Volatile var capabilityReachable = true

    /** Uris of the remote activities started on this node. */
    val remoteActivities = CopyOnWriteArrayList<String>()

    /** If set, remote activities on this node fail with this status. */
    @Volatile var failRemoteActivity: String? = null

    /** If false, a remote activity on this node never gets an answer (companion app silent). */
    @Volatile var answerRemoteActivity = true

    /** Reported as [WearNode.isNearby] to other nodes. */
    @Volatile var nearby = true

    /** If set, messages to this node fail with this status. */
    @Volatile var failMessages: String? = null

    val startCount = AtomicInteger()

    /** The next this many dataItems calls fail. */
    val failDataItems = AtomicInteger()

    private class FakeChannel(
        override val nodeId: String,
        override val path: String,
        val input: Pipe,
        val output: Pipe
    ) : DataLayer.Channel

    private val channels = ConcurrentHashMap<String, FakeChannel>()

    override suspend fun start(listener: DataLayer.Listener) {
        startCount.incrementAndGet()
        this.listener = listener
    }

    override fun stop() {
        listener = null
    }

    override suspend fun localNode() = WearNode(id, "Node $id", isNearby = true)

    override suspend fun connectedNodes() =
        network.nodes.values.filter { it.id != id && it.reachable }.map { it.node() }

    override suspend fun capableNodes(capability: String, reachableOnly: Boolean) =
        network.nodes.values
            .filter {
                capability in it.capabilities &&
                    (!reachableOnly || (it.reachable && it.capabilityReachable) || it.id == id)
            }
            .map { it.node() }

    override suspend fun addLocalCapability(name: String) {
        capabilities.add(name)
    }

    override suspend fun removeLocalCapability(name: String) {
        capabilities.remove(name)
    }

    override suspend fun watchCapability(name: String) {}

    override suspend fun sendMessage(nodeId: String, path: String, data: ByteArray) {
        val target = network.nodes[nodeId]?.takeIf { it.reachable }
            ?: throw DataLayerException("TARGET_NODE_NOT_CONNECTED", "Node $nodeId is not connected")
        target.failMessages?.let { throw DataLayerException(it, "Sending to $nodeId failed") }
        target.listener?.onMessage(id, path, data)
    }

    override suspend fun startRemoteActivity(nodeId: String, uri: String) {
        val target = network.nodes[nodeId]?.takeIf { it.reachable && it.id != id }
            ?: throw DataLayerException("TARGET_NODE_NOT_CONNECTED", "Device $nodeId is not connected")
        target.failRemoteActivity?.let { throw DataLayerException(it, "Remote activity on $nodeId failed") }
        if (!target.answerRemoteActivity) awaitCancellation()
        target.remoteActivities += uri
    }

    override suspend fun putDataItem(path: String, data: ByteArray) = network.putItem(id, path, data)

    /** This node's side of the open channel on [path]. */
    fun channel(path: String): DataLayer.Channel? = channels[path]

    fun channelPaths(): Set<String> = channels.keys

    override suspend fun dataItems(pathPrefix: String) = if (failDataItems.getAndDecrement() > 0) {
        throw DataLayerException("INTERNAL_ERROR", "dataItems failed")
    } else network.items.entries
        .filter { it.key.second.startsWith(pathPrefix) }
        .map { DataLayerItem(it.key.first, it.key.second, it.value) }

    override suspend fun deleteDataItem(nodeId: String, path: String) = network.deleteItem(nodeId, path)

    override suspend fun deleteDataItems(pathPrefix: String): Int {
        val keys = network.items.keys.filter { it.second.startsWith(pathPrefix) }
        keys.forEach { network.deleteItem(it.first, it.second) }
        return keys.size
    }

    override suspend fun openChannel(nodeId: String, path: String): DataLayer.Channel {
        val target = network.nodes[nodeId]?.takeIf { it.reachable }
            ?: throw DataLayerException("TARGET_NODE_NOT_CONNECTED", "Node $nodeId is not connected")
        val toTarget = Pipe()
        val toUs = Pipe()
        val local = FakeChannel(nodeId, path, input = toUs, output = toTarget)
        val remote = FakeChannel(id, path, input = toTarget, output = toUs)
        channels[path] = local
        target.channels[path] = remote
        target.listener?.onChannelOpened(remote)
        return local
    }

    override suspend fun channelInput(channel: DataLayer.Channel): InputStream = (channel as FakeChannel).input.input

    override suspend fun channelOutput(channel: DataLayer.Channel): OutputStream = (channel as FakeChannel).output.output

    override suspend fun closeChannel(channel: DataLayer.Channel, appErrorCode: Int) {
        val fake = channel as FakeChannel
        if (channels.remove(fake.path) == null) return
        fake.output.output.close()
        val remote = network.nodes[fake.nodeId] ?: return
        val remoteChannel = remote.channels.remove(fake.path) ?: return
        remoteChannel.output.output.close()
        remote.listener?.onChannelClosed(remoteChannel, ChannelSide.BOTH, 1, appErrorCode)
    }

    private fun node() = WearNode(id, "Node $id", isNearby = nearby)
}

/** Unbounded blocking byte pipe. Closing the output ends the input; closing the input fails reads. */
internal class Pipe {
    private val lock = Object()
    private val buffer = java.io.ByteArrayOutputStream()
    private var readPos = 0
    private var writerClosed = false
    private var readerClosed = false

    val output = object : OutputStream() {
        override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)

        override fun write(b: ByteArray, off: Int, len: Int) = synchronized(lock) {
            if (writerClosed || readerClosed) throw IOException("Pipe closed")
            buffer.write(b, off, len)
            lock.notifyAll()
        }

        override fun close() = synchronized(lock) {
            writerClosed = true
            lock.notifyAll()
        }
    }

    val input = object : InputStream() {
        override fun read(): Int {
            val one = ByteArray(1)
            return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xFF
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int = synchronized(lock) {
            while (true) {
                if (readerClosed) throw IOException("Pipe closed")
                val available = buffer.size() - readPos
                if (available > 0) {
                    val count = minOf(len, available)
                    System.arraycopy(buffer.toByteArray(), readPos, b, off, count)
                    readPos += count
                    return count
                }
                if (writerClosed) return -1
                lock.wait()
            }
            @Suppress("UNREACHABLE_CODE")
            -1
        }

        override fun close() = synchronized(lock) {
            readerClosed = true
            lock.notifyAll()
        }
    }
}

internal fun tempFile(content: ByteArray, name: String = "data.bin"): File =
    File(Files.createTempDirectory("send").toFile(), name).apply { writeBytes(content) }
