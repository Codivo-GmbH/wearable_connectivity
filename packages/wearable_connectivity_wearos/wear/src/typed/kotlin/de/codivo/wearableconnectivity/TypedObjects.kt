package de.codivo.wearableconnectivity

import com.google.protobuf.MessageLite
import com.google.protobuf.Parser
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.mapNotNull
import java.io.File

/**
 * A protobuf message type sent with [transferObject]. [name] is the full proto name
 * (`package.Message`), the same on every platform: lite messages do not carry it at runtime.
 *
 * `ObjectType("example.Greeting", Greeting.parser())`
 *
 * The app brings the protobuf runtime (`protobuf-javalite` or `protobuf-java`).
 */
class ObjectType<T : MessageLite>(val name: String, val parser: Parser<T>)

/**
 * Sends [value] as a file to node [nodeId], or without it to the first reachable node with the app.
 * Returns the transfer id (see [WearableConnectivity.transferFile]).
 */
suspend fun <T : MessageLite> WearableConnectivity.transferObject(
    type: ObjectType<T>,
    value: T,
    nodeId: String? = null
): String {
    val file = File.createTempFile("object", ".pb")
    file.writeBytes(value.toByteArray())
    return try {
        transferFile(file, mapOf(Protocol.KEY_OBJECT_TYPE to type.name), ChannelStorage.None, nodeId, deleteAfter = true)
    } catch (e: Exception) {
        file.delete()
        throw e
    }
}

/**
 * Received objects of [type]; other types and plain files are skipped. Collect it once per type:
 * the received file is deleted after parsing. A file that cannot be parsed is reported on
 * [WearableConnectivity.errors].
 */
fun <T : MessageLite> WearableConnectivity.objects(type: ObjectType<T>): Flow<T> =
    allFiles.filter { it.metadata[Protocol.KEY_OBJECT_TYPE] == type.name }.mapNotNull { received ->
        try {
            type.parser.parseFrom(received.file.readBytes())
        } catch (e: Exception) {
            reportError(ConnectivityError("invalidObject", "Cannot parse ${type.name}: ${e.message}"))
            null
        } finally {
            received.file.delete()
            received.file.parentFile?.delete()
        }
    }
