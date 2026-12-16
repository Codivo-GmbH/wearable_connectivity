package de.codivo.wearableconnectivity

import fixture.DemoOuterClass.Demo
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class TypedObjectsTest {
    private val type = ObjectType("fixture.Demo", Demo.parser())
    private val demo = Demo.newBuilder().setName("dive").setDepthCm(1850).build()

    @Test
    fun bytesMatchTheOtherPlatforms() {
        // Same bytes as the Dart and Swift fixture tests.
        val expected = byteArrayOf(0x0A, 0x04, 0x64, 0x69, 0x76, 0x65, 0x10, 0xBA.toByte(), 0x0E)
        assertArrayEquals(expected, demo.toByteArray())
    }

    @Test
    fun objectRoundTrip() = runBlocking {
        val network = FakeNetwork()
        val phone = network.connectivity(network.node("phone")).apply { activate() }
        val watch = network.connectivity(network.node("watch")).apply { activate() }
        try {
            val received = async(start = CoroutineStart.UNDISPATCHED) {
                withTimeout(5_000) { watch.objects(type).first() }
            }
            val files = async(start = CoroutineStart.UNDISPATCHED) {
                kotlinx.coroutines.withTimeoutOrNull(1_000) { watch.files.first() }
            }

            phone.transferObject(type, demo)

            assertEquals(demo, received.await())
            assertEquals(null, files.await())
        } finally {
            phone.close()
            watch.close()
        }
    }

    @Test
    fun objectGoesToTheGivenNode() = runBlocking {
        val network = FakeNetwork()
        val phone = network.connectivity(network.node("phone")).apply { activate() }
        val watchA = network.connectivity(network.node("watchA")).apply { activate() }
        val watchB = network.connectivity(network.node("watchB").also { it.nearby = false }).apply { activate() }
        try {
            val receivedB = async(start = CoroutineStart.UNDISPATCHED) {
                withTimeout(5_000) { watchB.objects(type).first() }
            }
            val receivedA = async(start = CoroutineStart.UNDISPATCHED) {
                kotlinx.coroutines.withTimeoutOrNull(1_000) { watchA.objects(type).first() }
            }

            phone.transferObject(type, demo, nodeId = "watchB")

            assertEquals(demo, receivedB.await())
            assertEquals(null, receivedA.await())
        } finally {
            listOf(phone, watchA, watchB).forEach { it.close() }
        }
    }
}
