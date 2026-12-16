package de.codivo.wearableconnectivity

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

class ChannelFramingTest {

    private fun frame(header: ChannelHeader, payload: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        ChannelFraming.writeHeader(out, header)
        out.write(payload)
        return out.toByteArray()
    }

    private class FakeSink : ChannelFileSink {
        val written = ByteArrayOutputStream()
        var committed = false
        var discarded = false
        override fun open(): OutputStream = written
        override fun commit(): String {
            committed = true
            return "content://fake/1"
        }

        override fun discard() {
            discarded = true
        }
    }

    @Test
    fun headerRoundTripWithoutStorage() {
        val bytes = frame(ChannelHeader(3, ChannelStorage.None), byteArrayOf(1, 2, 3))
        val header = ChannelFraming.readHeader(ByteArrayInputStream(bytes))
        assertEquals(ChannelHeader(3, ChannelStorage.None), header)
    }

    @Test
    fun headerRoundTripWithDownloads() {
        val storage = ChannelStorage.Downloads("Example/logs", "watch_logs_20261015_120000.zip")
        val bytes = frame(ChannelHeader(0, storage), ByteArray(0))
        assertEquals(ChannelHeader(0, storage), ChannelFraming.readHeader(ByteArrayInputStream(bytes)))
    }

    @Test(expected = IOException::class)
    fun legacyLengthPrefixIsRejected() {
        //Pre-WOC2 framing: just an 8 byte length.
        val out = ByteArrayOutputStream()
        DataOutputStream(out).writeLong(5)
        out.write(ByteArray(5))
        ChannelFraming.readHeader(ByteArrayInputStream(out.toByteArray()))
    }

    @Test(expected = IOException::class)
    fun invalidStorageInHeaderIsRejected() {
        val bytes = frame(ChannelHeader(0, ChannelStorage.Downloads("../etc", "x.zip")), ByteArray(0))
        ChannelFraming.readHeader(ByteArrayInputStream(bytes))
    }

    @Test
    fun copyPayloadStopsAtAnnouncedLength() {
        val input = ByteArrayInputStream(ByteArray(100) { it.toByte() })
        val output = ByteArrayOutputStream()
        val copied = ChannelFraming.copyPayload(input, output, 40) {}
        assertEquals(40, copied)
        assertArrayEquals(ByteArray(40) { it.toByte() }, output.toByteArray())
        assertEquals(60, input.available())
    }

    @Test
    fun copyPayloadSpansSeveralChunks() {
        val size = ChannelFraming.CHUNK_SIZE * 2 + 17
        val progress = mutableListOf<Long>()
        val copied = ChannelFraming.copyPayload(
            ByteArrayInputStream(ByteArray(size)), ByteArrayOutputStream(), size.toLong()
        ) { progress.add(it) }
        assertEquals(size.toLong(), copied)
        assertEquals(size.toLong(), progress.last())
    }

    @Test
    fun ackRoundTrip() {
        val ok = ByteArrayOutputStream().also { ChannelFraming.writeAck(it, true) }
        val failed = ByteArrayOutputStream().also { ChannelFraming.writeAck(it, false) }
        assertTrue(ChannelFraming.readAck(ByteArrayInputStream(ok.toByteArray())))
        assertFalse(ChannelFraming.readAck(ByteArrayInputStream(failed.toByteArray())))
        assertFalse(ChannelFraming.readAck(ByteArrayInputStream(ByteArray(0))))
    }

    @Test
    fun ackReadErrorCountsAsNotPersisted() {
        val broken = object : InputStream() {
            override fun read(): Int = throw IOException("closed")
        }
        assertFalse(ChannelFraming.readAck(broken))
    }

    @Test
    fun validateStorage() {
        assertNull(ChannelFraming.validateStorage("Example/logs", "a.zip"))
        assertNull(ChannelFraming.validateStorage("", "a.zip"))
        assertNotNull(ChannelFraming.validateStorage("Example/../x", "a.zip"))
        assertNotNull(ChannelFraming.validateStorage("/Example", "a.zip"))
        assertNotNull(ChannelFraming.validateStorage("Example//logs", "a.zip"))
        assertNotNull(ChannelFraming.validateStorage("Example\\logs", "a.zip"))
        assertNotNull(ChannelFraming.validateStorage("Example", ""))
        assertNotNull(ChannelFraming.validateStorage("Example", "a/b.zip"))
        assertNotNull(ChannelFraming.validateStorage("Example", ".."))
    }

    @Test
    fun receiveCommitsAndAcksCompletePayload() {
        val payload = ByteArray(1000) { (it % 7).toByte() }
        val storage = ChannelStorage.Downloads("Example/logs", "a.zip")
        val sink = FakeSink()
        val ack = ByteArrayOutputStream()
        val outcome = ChannelReceiver.receive(
            input = ByteArrayInputStream(frame(ChannelHeader(1000, storage), payload)),
            openAckOutput = { ack },
            sinkFor = { header ->
                assertEquals(storage, header.storage)
                sink
            }
        )
        assertEquals(ReceiveOutcome.Completed("content://fake/1", storage, ackDelivered = true), outcome)
        assertArrayEquals(payload, sink.written.toByteArray())
        assertTrue(sink.committed)
        assertFalse(sink.discarded)
        assertTrue(ChannelFraming.readAck(ByteArrayInputStream(ack.toByteArray())))
    }

    @Test
    fun receiveDiscardsShortPayloadAndNacks() {
        val sink = FakeSink()
        val ack = ByteArrayOutputStream()
        val outcome = ChannelReceiver.receive(
            input = ByteArrayInputStream(frame(ChannelHeader(1000, ChannelStorage.None), ByteArray(400))),
            openAckOutput = { ack },
            sinkFor = { sink }
        )
        assertTrue(outcome is ReceiveOutcome.Failed)
        assertFalse(sink.committed)
        assertTrue(sink.discarded)
        assertArrayEquals(byteArrayOf(0), ack.toByteArray())
    }

    @Test
    fun receiveWithoutSinkNacks() {
        val ack = ByteArrayOutputStream()
        val outcome = ChannelReceiver.receive(
            input = ByteArrayInputStream(frame(ChannelHeader(3, ChannelStorage.None), byteArrayOf(1, 2, 3))),
            openAckOutput = { ack },
            sinkFor = { null }
        )
        assertTrue(outcome is ReceiveOutcome.Failed)
        assertArrayEquals(byteArrayOf(0), ack.toByteArray())
    }

    @Test
    fun receiveDiscardsWhenCommitFails() {
        val sink = object : ChannelFileSink {
            var discarded = false
            override fun open(): OutputStream = ByteArrayOutputStream()
            override fun commit(): String = throw IOException("MediaStore update failed")
            override fun discard() {
                discarded = true
            }
        }
        val ack = ByteArrayOutputStream()
        val outcome = ChannelReceiver.receive(
            input = ByteArrayInputStream(frame(ChannelHeader(2, ChannelStorage.None), byteArrayOf(1, 2))),
            openAckOutput = { ack },
            sinkFor = { sink }
        )
        assertTrue(outcome is ReceiveOutcome.Failed)
        assertTrue(sink.discarded)
        assertArrayEquals(byteArrayOf(0), ack.toByteArray())
    }

    @Test
    fun ackFailureAfterCommitKeepsTheFile() {
        val sink = FakeSink()
        val outcome = ChannelReceiver.receive(
            input = ByteArrayInputStream(frame(ChannelHeader(2, ChannelStorage.None), byteArrayOf(1, 2))),
            openAckOutput = { throw IOException("sender already closed the channel") },
            sinkFor = { sink }
        )
        assertEquals(
            ReceiveOutcome.Completed("content://fake/1", ChannelStorage.None, ackDelivered = false),
            outcome
        )
        assertTrue(sink.committed)
        assertFalse(sink.discarded)
    }
}
