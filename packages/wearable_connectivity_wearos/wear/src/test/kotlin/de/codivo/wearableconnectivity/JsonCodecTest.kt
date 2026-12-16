package de.codivo.wearableconnectivity

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class JsonCodecTest {
    private fun roundTrip(map: Map<String, Any?>) = JsonCodec.decode(JsonCodec.encode(map))

    @Test
    fun numbersKeepTheirKind() {
        val decoded = roundTrip(mapOf("double" to 1.0, "int" to 7, "long" to Long.MAX_VALUE, "exp" to 1e20))
        assertEquals(1.0, decoded["double"])
        assertTrue(decoded["double"] is Double)
        assertEquals(7L, decoded["int"])
        assertEquals(Long.MAX_VALUE, decoded["long"])
        assertEquals(1e20, decoded["exp"])
    }

    @Test
    fun nestedValuesUnicodeAndBool() {
        val map = mapOf(
            "list" to listOf(1L, "two", listOf(3.5), mapOf("x" to true)),
            "map" to mapOf("deep" to mapOf("ü" to "日本 🙂")),
            "flag" to false
        )
        assertEquals(map, roundTrip(map))
    }

    @Test
    fun rejectsNullNonStringKeysAndNonFiniteNumbers() {
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.encode(mapOf("a" to null)) }
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.encode(mapOf("a" to mapOf(1 to 2))) }
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.encode(mapOf("a" to Double.NaN)) }
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.encode(mapOf("a" to Any())) }
    }

    @Test
    fun decodeRejectsNonObjects() {
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.decode("[1]".encodeToByteArray()) }
        assertThrows(IllegalArgumentException::class.java) { JsonCodec.decode("{".encodeToByteArray()) }
    }
}
