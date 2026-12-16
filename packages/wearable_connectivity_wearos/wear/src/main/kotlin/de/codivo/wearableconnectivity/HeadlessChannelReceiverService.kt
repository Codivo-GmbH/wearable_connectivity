package de.codivo.wearableconnectivity

import android.util.Log
import com.google.android.gms.tasks.Task
import com.google.android.gms.tasks.Tasks
import com.google.android.gms.wearable.ChannelClient
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableListenerService
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

private const val STREAM_TIMEOUT_SECONDS = 30L

/** Blocking await for Channel API tasks; only valid off the main thread. */
internal fun <T> Task<T>.awaitBlocking(): T =
    Tasks.await(this, STREAM_TIMEOUT_SECONDS, TimeUnit.SECONDS)

/**
 * Receives channel file transfers while no [WearableConnectivity] instance listens, e.g. when the
 * app is not running. Opt in: the app declares it in its manifest with a CHANNEL_EVENT intent
 * filter and `pathPrefix="/wearable_connectivity/file"`; the library manifest declares nothing.
 *
 * Only files the sender asked to store (`storage` on `transferFile`) are stored. Without a
 * storage target nothing is stored and the sender gets `failed`. Headless transfers are not
 * delivered to the app.
 *
 * The transfer runs blocking inside [onChannelOpened]: the callback runs on the service's worker
 * thread and the service is destroyed shortly after the callback returns.
 */
class HeadlessChannelReceiverService : WearableListenerService() {
    companion object {
        private const val TAG = "HeadlessChannelReceiver"

        /**
         * Started [WearableConnectivity] instances in this process. While one is started it
         * receives every channel, and the service steps aside so a transfer is never read twice.
         */
        internal val activeReceivers = AtomicInteger(0)
    }

    override fun onChannelOpened(channel: ChannelClient.Channel) {
        if (activeReceivers.get() > 0) {
            Log.d(TAG, "Skipping ${channel.path}, a running instance receives it")
            return
        }
        val client = Wearable.getChannelClient(applicationContext)
        val outcome = try {
            client.getInputStream(channel).awaitBlocking().use { input ->
                ChannelReceiver.receive(
                    input = input,
                    openAckOutput = { client.getOutputStream(channel).awaitBlocking() },
                    sinkFor = { header -> storageSinkOf(applicationContext, header.storage) }
                )
            }
        } catch (e: Exception) {
            ReceiveOutcome.Failed(e.message ?: e.toString())
        }
        when (outcome) {
            is ReceiveOutcome.Completed -> Log.i(
                TAG,
                "Stored ${channel.path} at ${outcome.location}, sender notified: ${outcome.ackDelivered}"
            )
            is ReceiveOutcome.Failed -> {
                Log.w(TAG, "Transfer on ${channel.path} failed: ${outcome.reason}")
                try {
                    client.close(channel, CHANNEL_APP_ERROR_FAILED).awaitBlocking()
                } catch (_: Exception) {
                }
            }
        }
    }
}
