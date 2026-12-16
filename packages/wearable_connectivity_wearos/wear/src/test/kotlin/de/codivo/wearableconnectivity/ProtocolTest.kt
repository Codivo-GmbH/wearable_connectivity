package de.codivo.wearableconnectivity

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolTest {
    @Test
    fun filePathRoundTrip() {
        val metadata = mapOf("wc_id" to "id-1", "wc_name" to "a b.txt", "kind" to "log", "n" to 2L)
        val path = Protocol.filePath("id-1", metadata)
        assertTrue(path.startsWith("/wearable_connectivity/file/id-1/"))
        assertEquals(metadata, Protocol.fileMetadata(path))
    }

    @Test
    fun filePathRejectsLargeMetadata() {
        assertThrows(IllegalArgumentException::class.java) {
            Protocol.filePath("id", mapOf("big" to "x".repeat(800)))
        }
    }

    @Test
    fun fileMetadataOfForeignPathsIsNull() {
        assertNull(Protocol.fileMetadata("/other/file/x/abc"))
        assertNull(Protocol.fileMetadata("/wearable_connectivity/file/x/not-base64!"))
    }

    @Test
    fun inboundStripsProtocolKeysAndSetsNode() {
        val map = mapOf("wc_id" to "1", "wc_name" to "n", "wc_time" to 5L, "wc_node" to "fake", "wo_type" to "t", "a" to 1L)
        assertEquals(mapOf("wo_type" to "t", "a" to 1L, "wc_node" to "real"), Protocol.inbound(map, "real"))
    }
}
