package de.codivo.wearableconnectivity

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.OutputStream
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.random.Random
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

class WearableConnectivityTest {
    private val network = FakeNetwork()
    private val phone = network.node("phone")
    private val instances = mutableListOf<WearableConnectivity>()
    private val collectors = Job()

    @After
    fun tearDown() {
        collectors.cancel()
        instances.forEach { it.close() }
    }

    private fun create(
        layer: FakeDataLayer,
        storageSink: (ChannelStorage) -> ChannelFileSink? = { null },
        clock: () -> Long = System::currentTimeMillis,
        remoteActivityTimeout: Duration = 10.seconds
    ) = network.connectivity(layer, storageSink, clock, remoteActivityTimeout).also { instances += it }

    private suspend fun connect(layer: FakeDataLayer, clock: () -> Long = System::currentTimeMillis) =
        create(layer, clock = clock).also { it.activate() }

    /** Collects [flow] from now on into the returned list. */
    private fun <T> kotlinx.coroutines.CoroutineScope.record(flow: Flow<T>): List<T> {
        val list = CopyOnWriteArrayList<T>()
        launch(collectors, start = CoroutineStart.UNDISPATCHED) { flow.collect { list += it } }
        return list
    }

    private suspend fun until(condition: () -> Boolean) = withTimeout(5_000) {
        while (!condition()) delay(10)
    }

    /** Lets asynchronous deliveries that should not happen show up. */
    private suspend fun settle() = delay(300)

    private suspend fun failure(block: suspend () -> Unit): Throwable =
        runCatching { block() }.exceptionOrNull() ?: throw AssertionError("Expected an exception")

    // ---- Messages ----

    @Test
    fun sendMessageGoesToOneNodeNearbyFirstWithTheSenderNode() = runBlocking {
        val a = connect(network.node("watchA").also { it.nearby = false })
        val b = connect(network.node("watchB"))
        val c = connect(network.node("watchC"))
        // Running, but without the protocol capability.
        val other = connect(network.node("other")).also { it.removeLocalCapability(Protocol.CAPABILITY) }
        val p = connect(phone)
        val got = listOf(a, b, c, other).map { record(it.messages) }

        p.sendMessage(mapOf("hi" to 1, "wc_node" to "spoofed"))

        until { got.sumOf { it.size } == 1 }
        settle()
        val (gotA, gotB, gotC, gotOther) = got
        assertTrue(gotA.isEmpty() && gotOther.isEmpty())
        // The first nearby node of the reachable ones.
        val received = (gotB + gotC).single()
        assertEquals(mapOf("hi" to 1L, "wc_node" to "phone"), received.data)
        assertFalse(received.expectsReply)
    }

    @Test
    fun withoutNearbyNodesTheFirstReachableNodeIsUsed() = runBlocking {
        val a = connect(network.node("watchA").also { it.nearby = false })
        val b = connect(network.node("watchB").also { it.nearby = false })
        val p = connect(phone)
        val gotA = record(a.messages)
        val gotB = record(b.messages)

        p.sendMessage(mapOf("a" to 1))

        until { gotA.size + gotB.size == 1 }
        settle()
        assertEquals(1, gotA.size + gotB.size)
    }

    @Test
    fun sendMessageGoesToTheGivenNodeOnly() = runBlocking {
        val a = connect(network.node("watchA"))
        val b = connect(network.node("watchB").also { it.nearby = false })
        val p = connect(phone)
        val gotA = record(a.messages)
        val gotB = record(b.messages)

        p.sendMessage(mapOf("a" to 1), nodeId = "watchB")

        until { gotB.size == 1 }
        settle()
        assertTrue(gotA.isEmpty())
    }

    @Test
    fun sendsToAnUnknownUnreachableOrAppLessNodeThrowNotReachable() = runBlocking {
        connect(network.node("watch"))
        network.node("away").reachable = false
        network.node("noApp", capable = false)
        val p = connect(phone)

        for (node in listOf("unknown", "away", "noApp", "phone")) {
            val sends = listOf<suspend () -> Unit>(
                { p.sendMessage(mapOf("a" to 1), nodeId = node) },
                { p.sendMessageWithReply(mapOf("a" to 1), 200.milliseconds, nodeId = node) },
                { p.transferFile(tempFile(byteArrayOf(1)), nodeId = node) }
            )
            for (send in sends) {
                val error = failure { send() } as MessageException
                assertEquals(node, MessageException.NOT_REACHABLE, error.code)
            }
        }
    }

    @Test
    fun sendMessageWithoutCapableReachableNodeThrowsNotReachable() = runBlocking {
        network.node("other", capable = false)
        network.node("watch").reachable = false
        val p = connect(phone)

        val error = failure { p.sendMessage(mapOf("a" to 1)) } as MessageException

        assertEquals(MessageException.NOT_REACHABLE, error.code)
        assertFalse(p.isReachable())
    }

    @Test
    fun sendMessageThrowsTheSendError() = runBlocking {
        connect(network.node("watch"))
        network.nodes["watch"]!!.failMessages = "INTERNAL_ERROR"
        val p = connect(phone)

        val error = failure { p.sendMessage(mapOf("a" to 1)) } as MessageException

        assertEquals("INTERNAL_ERROR", error.code)
    }

    @Test
    fun invalidMessageIsRejectedBeforeSending() = runBlocking {
        val p = connect(phone)
        assertTrue(failure { p.sendMessage(mapOf("a" to null)) } is IllegalArgumentException)
    }

    @Test
    fun replyComesFromTheGivenNode() = runBlocking {
        val a = connect(network.node("watchA"))
        val b = connect(network.node("watchB").also { it.nearby = false })
        val p = connect(phone)
        launch(collectors) { a.messages.first().reply(mapOf("from" to "a")) }
        launch(collectors) { b.messages.first().reply(mapOf("from" to "b")) }
        delay(50)

        val reply = p.sendMessageWithReply(mapOf("q" to 1), nodeId = "watchB")

        assertEquals(mapOf("from" to "b", "wc_node" to "watchB"), reply)
    }

    @Test
    fun replyIsAllowedOnce() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val second = CompletableResult()
        launch(collectors) {
            val message = a.messages.first()
            assertTrue(message.expectsReply)
            message.reply(mapOf("n" to 1))
            second.error = runCatching { message.reply(mapOf("n" to 2)) }.exceptionOrNull()
        }
        delay(50)

        assertEquals(mapOf("n" to 1L, "wc_node" to "watch"), p.sendMessageWithReply(mapOf("q" to 1)))
        until { second.error != null }
        assertTrue(second.error is IllegalStateException)
    }

    private class CompletableResult {
        @Volatile var error: Throwable? = null
    }

    @Test
    fun sendMessageWithReplyTimesOut() = runBlocking {
        connect(network.node("watch"))
        val p = connect(phone)

        val error = failure { p.sendMessageWithReply(mapOf("q" to 1), timeout = 200.milliseconds) } as MessageException

        assertEquals(MessageException.TIMEOUT, error.code)
    }

    // ---- Application context ----

    @Test
    fun applicationContextOwnAndReceived() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val gotA = record(a.applicationContexts)
        val gotP = record(p.applicationContexts)

        p.updateApplicationContext(mapOf("v" to 1))

        until { gotA.size == 1 }
        assertEquals(mapOf("v" to 1L, "wc_node" to "phone"), gotA.single())
        assertEquals(mapOf("v" to 1L), p.applicationContext())
        assertEquals(mapOf("v" to 1L, "wc_node" to "phone"), a.receivedApplicationContext())
        assertEquals(emptyMap<String, Any>(), a.applicationContext())
        assertEquals(emptyMap<String, Any>(), p.receivedApplicationContext())
        settle()
        assertTrue(gotP.isEmpty())
    }

    @Test
    fun newestContextBySenderClockWins() = runBlocking {
        val newer = connect(network.node("watchA"), clock = { 2_000 })
        val older = connect(network.node("watchB"), clock = { 1_000 })
        val p = connect(phone)
        val got = record(p.applicationContexts)

        newer.updateApplicationContext(mapOf("from" to "a"))
        until { got.size == 1 }
        older.updateApplicationContext(mapOf("from" to "b"))
        settle()

        assertEquals(listOf(mapOf("from" to "a", "wc_node" to "watchA")), got.toList())
        assertEquals(mapOf("from" to "a", "wc_node" to "watchA"), p.receivedApplicationContext())
    }

    @Test
    fun firstActivateEmitsAnExistingContextOnce() = runBlocking {
        val p = connect(phone)
        p.updateApplicationContext(mapOf("v" to 1))
        val a = create(network.node("watch"))
        val got = record(a.applicationContexts)

        a.activate()
        a.activate()
        settle()

        assertEquals(listOf(mapOf("v" to 1L, "wc_node" to "phone")), got.toList())
        assertEquals(1, network.nodes["watch"]!!.startCount.get())
    }

    // ---- User info ----

    @Test
    fun userInfoReachesOneNodeNearbyFirstOnceAndIsDeleted() = runBlocking {
        val a = connect(network.node("watchA").also { it.nearby = false })
        val b = connect(network.node("watchB"))
        val p = connect(phone)
        val gotA = record(a.userInfos)
        val gotB = record(b.userInfos)
        val gotP = record(p.userInfos)

        val id = p.transferUserInfo(mapOf("u" to 1))

        until { gotB.size == 1 }
        assertEquals(mapOf("u" to 1L, "wc_node" to "phone"), gotB.single())
        until { network.items.isEmpty() }
        // A delivered item put again (e.g. a late duplicate) is not delivered twice.
        val body = JsonCodec.encode(mapOf("u" to 1, "wc_id" to id))
        network.putItem("phone", "/wearable_connectivity/userInfo/$id/watchB", body)
        settle()
        assertTrue(gotA.isEmpty())
        assertEquals(1, gotB.size)
        assertTrue(gotP.isEmpty())
    }

    @Test
    fun userInfoIsQueuedForANodeWithTheAppThatIsNotConnected() = runBlocking {
        network.node("away").reachable = false
        network.node("noApp", capable = false)
        val p = connect(phone)

        val byDefault = p.transferUserInfo(mapOf("u" to 1))
        val explicit = p.transferUserInfo(mapOf("u" to 2), nodeId = "away")

        assertEquals(
            setOf("/wearable_connectivity/userInfo/$byDefault/away", "/wearable_connectivity/userInfo/$explicit/away"),
            network.items.keys.map { it.second }.toSet()
        )
        for (node in listOf("unknown", "noApp", "phone")) {
            val error = failure { p.transferUserInfo(mapOf("u" to 3), nodeId = node) } as MessageException
            assertEquals(node, MessageException.NOT_REACHABLE, error.code)
        }
    }

    @Test
    fun userInfoPrefersAReachableNode() = runBlocking {
        network.node("away").reachable = false
        connect(network.node("watch").also { it.nearby = false })
        val p = connect(phone)

        p.transferUserInfo(mapOf("u" to 1))

        // Delivered to and deleted by "watch"; an item for "away" would stay.
        until { network.items.isEmpty() }
    }

    @Test
    fun userInfoQueuedBeforeActivateIsDeliveredOnActivate() = runBlocking {
        val watch = network.node("watch")
        val p = connect(phone)
        p.transferUserInfo(mapOf("u" to 1))
        val a = create(watch)
        val got = record(a.userInfos)

        a.activate()

        until { got.size == 1 }
        assertEquals(mapOf("u" to 1L, "wc_node" to "phone"), got.single())
        until { network.items.isEmpty() }
    }

    @Test
    fun userInfoWithoutCapableNodeThrowsNotReachable() = runBlocking {
        val p = connect(phone)
        val error = failure { p.transferUserInfo(mapOf("u" to 1)) } as MessageException
        assertEquals(MessageException.NOT_REACHABLE, error.code)
    }

    // ---- Files ----

    @Test
    fun fileRoundTripWithNameAndMetadata() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val events = record(p.fileTransfers)
        val files = record(a.files)
        val content = Random.nextBytes(200_000)

        val id = p.transferFile(tempFile(content, "log.txt"), mapOf("kind" to "log"))

        until { events.any { it.isTerminal } && files.size == 1 }
        assertEquals(FileTransferEvent(id, TransferState.COMPLETED, 1.0), events.last())
        assertTrue(events.dropLast(1).all { it.state == TransferState.IN_PROGRESS && it.id == id })
        val received = files.single()
        assertEquals("log.txt", received.file.name)
        assertArrayEquals(content, received.file.readBytes())
        assertEquals(mapOf("kind" to "log", "wc_node" to "phone"), received.metadata)
    }

    @Test
    fun emptyFileRoundTrip() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val events = record(p.fileTransfers)
        val files = record(a.files)

        p.transferFile(tempFile(ByteArray(0)))

        until { events.any { it.isTerminal } && files.size == 1 }
        assertEquals(TransferState.COMPLETED, events.last().state)
        assertEquals(0L, files.single().file.length())
    }

    @Test
    fun invalidSenderFileNameFallsBackToTheTransferId() = runBlocking {
        val a = connect(network.node("watch"))
        val files = record(a.files)

        val path = Protocol.filePath("id-1", mapOf("wc_id" to "id-1", "wc_name" to "../evil"))
        val channel = phone.openChannel("watch", path)
        phone.channelOutput(channel).apply {
            ChannelFraming.writeHeader(this, ChannelHeader(3, ChannelStorage.None))
            write(byteArrayOf(1, 2, 3))
            flush()
        }

        until { files.size == 1 }
        assertEquals("id-1", files.single().file.name)
        assertEquals("id-1", files.single().file.parentFile!!.name)
        assertTrue(ChannelFraming.readAck(phone.channelInput(channel)))
    }

    @Test
    fun fileGoesToTheGivenNode() = runBlocking {
        val a = connect(network.node("watchA"))
        val b = connect(network.node("watchB").also { it.nearby = false })
        val p = connect(phone)
        val filesA = record(a.files)
        val filesB = record(b.files)

        p.transferFile(tempFile(byteArrayOf(1, 2)), nodeId = "watchB")

        until { filesB.size == 1 }
        settle()
        assertTrue(filesA.isEmpty())
    }

    @Test
    fun transferFileRejectsBadArgumentsAndMissingNodes() = runBlocking {
        val p = connect(phone)
        assertTrue(failure { p.transferFile(File("/does/not/exist")) } is IllegalArgumentException)
        assertTrue(failure { p.transferFile(tempFile(byteArrayOf(1)), mapOf("big" to "x".repeat(900))) } is IllegalArgumentException)
        val error = failure { p.transferFile(tempFile(byteArrayOf(1))) } as MessageException
        assertEquals(MessageException.NOT_REACHABLE, error.code)
    }

    @Test
    fun cancelEndsWithExactlyOneCancelledEvent() = runBlocking {
        create(network.node("watch")) // capable but not listening: nobody acks
        val p = connect(phone)
        val events = record(p.fileTransfers)

        val id = p.transferFile(tempFile(Random.nextBytes(1_000)))
        until { events.isNotEmpty() }
        p.cancelFileTransfer(id)
        p.cancelFileTransfer(id)
        settle()

        assertEquals(listOf(TransferState.CANCELLED), events.filter { it.isTerminal }.map { it.state })
    }

    @Test
    fun receiverThatCannotStoreFailsTheTransfer() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val events = record(p.fileTransfers)
        val errors = record(a.errors)

        p.transferFile(tempFile(byteArrayOf(1, 2)), storage = ChannelStorage.Downloads("logs", "a.txt"))

        until { events.any { it.isTerminal } && errors.isNotEmpty() }
        assertEquals(TransferState.FAILED, events.last().state)
        assertEquals("receiveFailed", errors.single().code)
    }

    @Test
    fun storageTargetDeliversAStoredFile() = runBlocking {
        val stored = ByteArrayOutputStream()
        val a = create(network.node("watch"), storageSink = { storage ->
            assertEquals(ChannelStorage.Downloads("logs", "a.txt"), storage)
            object : ChannelFileSink {
                override fun open(): OutputStream = stored
                override fun commit() = "content://downloads/1"
                override fun discard() {}
            }
        }).also { it.activate() }
        val p = connect(phone)
        val storedFiles = record(a.storedFiles)
        val files = record(a.files)

        p.transferFile(tempFile(byteArrayOf(7, 8)), mapOf("k" to "v"), ChannelStorage.Downloads("logs", "a.txt"))

        until { storedFiles.size == 1 }
        assertEquals(StoredFile("content://downloads/1", mapOf("k" to "v", "wc_node" to "phone")), storedFiles.single())
        assertArrayEquals(byteArrayOf(7, 8), stored.toByteArray())
        assertTrue(files.isEmpty())
    }

    // ---- Reachability, devices, Wear OS only ----

    @Test
    fun reachabilityFollowsCapabilityEvents() = runBlocking {
        val watch = network.node("watch")
        val p = connect(phone)
        val reachability = record(p.reachability)
        val capabilities = record(p.capabilityChanges)

        watch.reachable = false
        phone.listener!!.onCapabilityChanged(Protocol.CAPABILITY, emptyList())
        until { reachability.size == 1 }
        watch.reachable = true
        // The event's node set can be empty while the node is reachable.
        phone.listener!!.onCapabilityChanged(Protocol.CAPABILITY, emptyList())
        until { reachability.size == 2 }

        assertEquals(listOf(false, true), reachability.toList())
        assertEquals(2, capabilities.size)
    }

    @Test
    fun devicesListConnectedNodesWithAppState() = runBlocking {
        network.node("watch")
        network.node("other", capable = false)
        val p = connect(phone)

        val devices = p.devices().associate { it.node.id to it.isAppInstalled }

        assertEquals(mapOf("watch" to true, "other" to false), devices)
    }

    @Test
    fun aConnectedNodeWithTheAppCountsAsInstalledWhileItsCapabilityIsNotReachable() = runBlocking {
        network.node("watch").capabilityReachable = false
        val p = connect(phone)

        assertEquals(listOf("watch" to true), p.devices().map { it.node.id to it.isAppInstalled })
        assertFalse(p.isReachable())
    }

    // ---- Remote activity ----

    @Test
    fun startRemoteActivityReachesTheGivenNode() = runBlocking {
        val watch = network.node("watch", capable = false)
        val other = network.node("other", capable = false)
        val p = create(phone)

        p.startRemoteActivity("watch", "https://example.com/a")

        assertEquals(listOf("https://example.com/a"), watch.remoteActivities)
        assertTrue(other.remoteActivities.isEmpty())
    }

    @Test
    fun openAppStoreOnWatchOpensTheStorePageOfThisApp() = runBlocking {
        val watch = network.node("watch", capable = false)
        val p = create(phone)

        p.openAppStoreOnWatch("watch")

        assertEquals(listOf("market://details?id=com.example.app"), watch.remoteActivities)
    }

    @Test
    fun remoteActivityToAnUnknownUnconnectedOrOwnNodeThrowsNotReachable() = runBlocking {
        network.node("away").reachable = false
        val p = create(phone)

        for (node in listOf("unknown", "away", "phone")) {
            val error = failure { p.openAppStoreOnWatch(node) } as MessageException
            assertEquals(node, MessageException.NOT_REACHABLE, error.code)
        }
    }

    @Test
    fun rejectedRemoteActivityThrowsItsCode() = runBlocking {
        network.node("watch").failRemoteActivity = "remoteActivityFailed"
        val p = create(phone)

        val error = failure { p.startRemoteActivity("watch", "https://example.com") } as MessageException

        assertEquals("remoteActivityFailed", error.code)
    }

    @Test
    fun remoteActivityWithoutAnswerTimesOut() = runBlocking {
        network.node("watch").answerRemoteActivity = false
        val p = create(phone, remoteActivityTimeout = 200.milliseconds)

        val error = failure { p.openAppStoreOnWatch("watch") } as MessageException

        assertEquals(MessageException.TIMEOUT, error.code)
    }

    @Test
    fun companionCallsWorkWithoutActivateAndRegisterNothing() = runBlocking {
        // The local node advertises nothing, so a registered capability would show.
        phone.capabilities.clear()
        network.node("watch")
        val store = network.node("noApp", capable = false)
        val p = create(phone)

        assertEquals(setOf("watch" to true, "noApp" to false), p.devices().map { it.node.id to it.isAppInstalled }.toSet())
        assertEquals(setOf("watch", "noApp"), p.connectedNodes().map { it.id }.toSet())
        assertEquals(listOf("watch"), p.capableNodes(Protocol.CAPABILITY).map { it.id })
        p.openAppStoreOnWatch("noApp")
        p.startRemoteActivity("watch", "https://example.com")

        assertEquals(listOf("market://details?id=com.example.app"), store.remoteActivities)
        assertEquals(0, phone.startCount.get())
        assertNull(phone.listener)
        assertTrue(phone.capabilities.isEmpty())
    }

    @Test
    fun appDataItems() = runBlocking {
        val a = connect(network.node("watch"))
        val p = connect(phone)
        val changes = record(a.dataChanges)

        p.putDataItem("/app/settings", mapOf("x" to 1))
        until { changes.size == 1 }
        assertEquals(listOf(WearDataItem("phone", "/app/settings", mapOf("x" to 1L))), a.dataItems("/app"))
        assertEquals(1, a.deleteDataItems("/app"))
        until { changes.size == 2 }

        assertEquals(DataItemChange("phone", "/app/settings", mapOf("x" to 1L), deleted = false), changes[0])
        assertEquals(DataItemChange("phone", "/app/settings", null, deleted = true), changes[1])
        assertTrue(failure { p.putDataItem("/wearable_connectivity/x", emptyMap()) } is IllegalArgumentException)
    }

    // ---- Review follow-ups ----

    @Test
    fun hostileTransferIdIsNotUsedAsAPath() = runBlocking {
        val a = connect(network.node("watch"))
        val files = record(a.files)

        val path = Protocol.filePath("x", mapOf("wc_id" to "../../escape", "wc_name" to "a.txt"))
        val channel = phone.openChannel("watch", path)
        phone.channelOutput(channel).apply {
            ChannelFraming.writeHeader(this, ChannelHeader(1, ChannelStorage.None))
            write(1)
            flush()
        }

        until { files.size == 1 }
        assertEquals(a.receiveDirectory, files.single().file.parentFile!!.parentFile)
    }

    @Test
    fun activateIsRetriedAfterAFailedCatchUp() = runBlocking {
        val watch = network.node("watch")
        connect(phone).transferUserInfo(mapOf("u" to 1))
        val a = create(watch)
        val got = record(a.userInfos)
        watch.failDataItems.set(1)

        assertTrue(failure { a.activate() } is DataLayerException)
        a.activate()

        until { got.size == 1 }
    }

    @Test
    fun channelClosedByTheReceiverEndsWithOneFailedEvent() = runBlocking {
        val watch = network.node("watch")
        create(watch) // not listening, never acks
        val p = connect(phone)
        val events = record(p.fileTransfers)

        p.transferFile(tempFile(Random.nextBytes(1_000)))
        until { watch.channelPaths().isNotEmpty() }
        watch.closeChannel(watch.channel(watch.channelPaths().single())!!, CHANNEL_APP_ERROR_FAILED)

        until { events.any { it.isTerminal } }
        settle()
        assertEquals(listOf(TransferState.FAILED), events.filter { it.isTerminal }.map { it.state })
    }

    @Test
    fun closeStopsARunningReceive() = runBlocking {
        val a = connect(network.node("watch"))
        val files = record(a.files)
        val path = Protocol.filePath("id-2", mapOf("wc_id" to "id-2", "wc_name" to "a.bin"))
        val channel = phone.openChannel("watch", path)
        phone.channelOutput(channel).apply {
            ChannelFraming.writeHeader(this, ChannelHeader(10, ChannelStorage.None))
            write(byteArrayOf(1, 2, 3))
            flush()
        }
        delay(100)

        a.close()
        settle()

        assertTrue(files.isEmpty())
        assertFalse(File(a.receiveDirectory, "id-2/a.bin").exists())
    }
}
