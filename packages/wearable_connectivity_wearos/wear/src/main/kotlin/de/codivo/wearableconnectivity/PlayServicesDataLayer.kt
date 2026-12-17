package de.codivo.wearableconnectivity

import android.content.Context
import android.content.Intent
import android.content.res.Resources
import android.net.Uri
import androidx.concurrent.futures.await
import androidx.wear.remote.interactions.RemoteActivityHelper
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.tasks.Task
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.ChannelClient
import com.google.android.gms.wearable.DataClient
import com.google.android.gms.wearable.DataEvent
import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.Node
import com.google.android.gms.wearable.PutDataRequest
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableStatusCodes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.tasks.await
import java.io.File
import java.io.InputStream
import java.io.OutputStream

/** Creates the instance for this process; call once and keep it. */
fun WearableConnectivity.Companion.create(context: Context): WearableConnectivity {
    val app = context.applicationContext
    return WearableConnectivity(
        layer = PlayServicesDataLayer(app),
        storageSink = { storageSinkOf(app, it) },
        receiveDirectory = File(app.cacheDir, "wearable_connectivity"),
        packageName = app.packageName,
        logger = AndroidLogger
    )
}

/** [DataLayer] on the Play Services Wearable clients. */
internal class PlayServicesDataLayer(private val context: Context) : DataLayer {
    // Lazy: an engine that never calls the plugin creates no Google API client.
    private val messages by lazy { Wearable.getMessageClient(context) }
    private val data by lazy { Wearable.getDataClient(context) }
    private val capabilities by lazy { Wearable.getCapabilityClient(context) }
    private val nodes by lazy { Wearable.getNodeClient(context) }
    private val channels by lazy { Wearable.getChannelClient(context) }
    // Its default executor is a thread per instance that never ends.
    private val remoteActivities by lazy { RemoteActivityHelper(context, Dispatchers.IO.asExecutor()) }

    @Volatile private var listener: DataLayer.Listener? = null
    private val watched = mutableSetOf(Protocol.CAPABILITY)

    private class PlayChannel(val channel: ChannelClient.Channel) : DataLayer.Channel {
        override val nodeId: String get() = channel.nodeId
        override val path: String get() = channel.path
    }

    private val messageListener = MessageClient.OnMessageReceivedListener { event ->
        listener?.onMessage(event.sourceNodeId, event.path, event.data)
    }

    private val dataListener = DataClient.OnDataChangedListener { buffer ->
        // The buffer is only valid during the callback: copy what is needed.
        for (event in buffer) {
            val uri = event.dataItem.uri
            val nodeId = uri.host ?: continue
            val path = uri.path ?: continue
            when (event.type) {
                DataEvent.TYPE_CHANGED ->
                    listener?.onDataChanged(DataLayerItem(nodeId, path, event.dataItem.data ?: ByteArray(0)))
                DataEvent.TYPE_DELETED -> listener?.onDataDeleted(nodeId, path)
            }
        }
    }

    private val capabilityListener = CapabilityClient.OnCapabilityChangedListener { info ->
        listener?.onCapabilityChanged(info.name, info.nodes.map { it.toWearNode() })
    }

    private val channelCallback = object : ChannelClient.ChannelCallback() {
        override fun onChannelOpened(channel: ChannelClient.Channel) {
            listener?.onChannelOpened(PlayChannel(channel))
        }

        override fun onInputClosed(channel: ChannelClient.Channel, closeReason: Int, appErrorCode: Int) {
            listener?.onChannelClosed(PlayChannel(channel), ChannelSide.INPUT, closeReason, appErrorCode)
        }

        override fun onOutputClosed(channel: ChannelClient.Channel, closeReason: Int, appErrorCode: Int) {
            listener?.onChannelClosed(PlayChannel(channel), ChannelSide.OUTPUT, closeReason, appErrorCode)
        }

        override fun onChannelClosed(channel: ChannelClient.Channel, closeReason: Int, appErrorCode: Int) {
            listener?.onChannelClosed(PlayChannel(channel), ChannelSide.BOTH, closeReason, appErrorCode)
        }
    }

    override suspend fun start(listener: DataLayer.Listener) {
        this.listener = listener
        messages.addListener(messageListener).call()
        data.addListener(dataListener).call()
        capabilities.addListener(capabilityListener, Protocol.CAPABILITY).call()
        channels.registerChannelCallback(channelCallback).call()
        // Counted only once the callback is registered, so the headless service never skips a
        // channel nobody receives.
        HeadlessChannelReceiverService.activeReceivers.incrementAndGet()
    }

    override fun stop() {
        if (listener == null) return
        listener = null
        HeadlessChannelReceiverService.activeReceivers.decrementAndGet()
        messages.removeListener(messageListener)
        data.removeListener(dataListener)
        synchronized(watched) { watched.forEach { capabilities.removeListener(capabilityListener, it) } }
        channels.unregisterChannelCallback(channelCallback)
    }

    override suspend fun localNode(): WearNode = nodes.localNode.call().toWearNode()

    override suspend fun connectedNodes(): List<WearNode> = nodes.connectedNodes.call().map { it.toWearNode() }

    override suspend fun capableNodes(capability: String, reachableOnly: Boolean): List<WearNode> {
        val filter = if (reachableOnly) CapabilityClient.FILTER_REACHABLE else CapabilityClient.FILTER_ALL
        return capabilities.getCapability(capability, filter).call().nodes.map { it.toWearNode() }
    }

    override suspend fun addLocalCapability(name: String) {
        try {
            capabilities.addLocalCapability(name).call()
        } catch (e: DataLayerException) {
            if (e.statusCode() != WearableStatusCodes.DUPLICATE_CAPABILITY) throw e
        }
    }

    override suspend fun removeLocalCapability(name: String) {
        try {
            capabilities.removeLocalCapability(name).call()
        } catch (e: DataLayerException) {
            if (e.statusCode() != WearableStatusCodes.UNKNOWN_CAPABILITY) throw e
        }
    }

    override suspend fun watchCapability(name: String) {
        if (synchronized(watched) { !watched.add(name) }) return
        capabilities.addListener(capabilityListener, name).call()
    }

    override suspend fun sendMessage(nodeId: String, path: String, data: ByteArray) {
        messages.sendMessage(nodeId, path, data).call()
    }

    override suspend fun startRemoteActivity(nodeId: String, uri: String) {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri)).addCategory(Intent.CATEGORY_BROWSABLE)
        try {
            remoteActivities.startRemoteActivity(intent, nodeId).await()
        } catch (e: CancellationException) {
            throw e
        } catch (e: IllegalArgumentException) {
            throw e
        } catch (e: RemoteActivityHelper.RemoteIntentException) {
            throw DataLayerException("remoteActivityFailed", e.message ?: "The remote activity was not started", e)
        } catch (e: Resources.NotFoundException) {
            // RemoteActivityHelper: "Device <id> is not connected" / "No devices connected".
            throw DataLayerException("TARGET_NODE_NOT_CONNECTED", e.message ?: "Node $nodeId is not connected", e)
        } catch (e: ApiException) {
            throw e.toDataLayerException()
        } catch (e: Exception) {
            // The watch-side Wear SDK path reports any Throwable.
            throw DataLayerException("remoteActivityFailed", e.message ?: e.toString(), e)
        }
    }

    override suspend fun putDataItem(path: String, data: ByteArray) {
        this.data.putDataItem(PutDataRequest.create(path).setData(data).setUrgent()).call()
    }

    override suspend fun dataItems(pathPrefix: String): List<DataLayerItem> {
        val buffer = data.getDataItems(wildcardUri(pathPrefix), DataClient.FILTER_PREFIX).call()
        try {
            return buffer.mapNotNull { item ->
                val nodeId = item.uri.host ?: return@mapNotNull null
                DataLayerItem(nodeId, item.uri.path ?: return@mapNotNull null, item.data ?: ByteArray(0))
            }
        } finally {
            buffer.release()
        }
    }

    override suspend fun deleteDataItem(nodeId: String, path: String) {
        val uri = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).authority(nodeId).path(path).build()
        data.deleteDataItems(uri, DataClient.FILTER_LITERAL).call()
    }

    override suspend fun deleteDataItems(pathPrefix: String): Int =
        data.deleteDataItems(wildcardUri(pathPrefix), DataClient.FILTER_PREFIX).call()

    override suspend fun openChannel(nodeId: String, path: String): DataLayer.Channel =
        PlayChannel(channels.openChannel(nodeId, path).call())

    override suspend fun channelInput(channel: DataLayer.Channel): InputStream =
        channels.getInputStream(channel.play()).call()

    override suspend fun channelOutput(channel: DataLayer.Channel): OutputStream =
        channels.getOutputStream(channel.play()).call()

    override suspend fun closeChannel(channel: DataLayer.Channel, appErrorCode: Int) {
        val play = channel.play()
        (if (appErrorCode == 0) channels.close(play) else channels.close(play, appErrorCode)).call()
    }

    private fun DataLayer.Channel.play() = (this as PlayChannel).channel

    private fun wildcardUri(path: String) = Uri.Builder().scheme(PutDataRequest.WEAR_URI_SCHEME).path(path).build()

    private fun Node.toWearNode() = WearNode(id, displayName, isNearby)

    private fun DataLayerException.statusCode() = (cause as? ApiException)?.statusCode

    /**
     * Awaits the task; maps Play Services failures to [DataLayerException]. A device without the
     * Wearable API (a phone without the Wear OS app) gets `unsupported`, the code watchOS uses.
     */
    private suspend fun <T> Task<T>.call(): T = try {
        await()
    } catch (e: ApiException) {
        throw e.toDataLayerException()
    }

    private fun ApiException.toDataLayerException() = if (statusCode == CommonStatusCodes.API_NOT_CONNECTED) {
        DataLayerException("unsupported", "The Wear OS Data Layer is not available on this device", this)
    } else {
        DataLayerException(WearableStatusCodes.getStatusCodeString(statusCode), message ?: "Data Layer call failed", this)
    }
}
