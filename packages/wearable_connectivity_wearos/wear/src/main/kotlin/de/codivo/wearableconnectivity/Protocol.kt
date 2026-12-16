package de.codivo.wearableconnectivity

import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi

/** Paths and reserved keys of the wearable_connectivity wire protocol (see packages/wearable_connectivity/README.md, "Wire protocol"). */
internal object Protocol {
    /** Capability every app using the protocol advertises (`res/values/wear.xml`). */
    const val CAPABILITY = "wearable_connectivity"

    const val ROOT = "/wearable_connectivity"
    const val MESSAGE = "$ROOT/message"
    const val REPLY = "$ROOT/reply/"
    const val CONTEXT = "$ROOT/applicationContext"
    const val USER_INFO = "$ROOT/userInfo/"
    const val FILE = "$ROOT/file/"

    const val KEY_ID = "wc_id"
    const val KEY_NAME = "wc_name"
    const val KEY_NODE = "wc_node"
    const val KEY_TIME = "wc_time"
    const val KEY_OBJECT_TYPE = "wo_type"

    /** Keys the protocol sets on the wire and strips before delivery ([KEY_NODE] is re-added). */
    private val INTERNAL_KEYS = setOf(KEY_ID, KEY_NAME, KEY_NODE, KEY_TIME)

    /** Assumed limit of a channel path; the file metadata travels in it. */
    const val MAX_FILE_PATH_BYTES = 1024

    /** A received map as the app sees it: protocol keys removed, the sender node in [KEY_NODE]. */
    fun inbound(map: Map<String, Any>, nodeId: String): Map<String, Any> =
        map.filterKeys { it !in INTERNAL_KEYS } + (KEY_NODE to nodeId)

    /** `<FILE><id>/<base64url(JSON metadata)>`. Throws [IllegalArgumentException] above the limit. */
    @OptIn(ExperimentalEncodingApi::class)
    fun filePath(id: String, metadata: Map<String, Any?>): String {
        val path = FILE + id + "/" + Base64.UrlSafe.encode(JsonCodec.encode(metadata))
        require(path.encodeToByteArray().size <= MAX_FILE_PATH_BYTES) {
            "File metadata is too large: the channel path holds at most $MAX_FILE_PATH_BYTES bytes"
        }
        return path
    }

    /** Metadata of a [filePath], or null if the path is not a valid file path. */
    @OptIn(ExperimentalEncodingApi::class)
    fun fileMetadata(path: String): Map<String, Any>? {
        if (!path.startsWith(FILE)) return null
        val encoded = path.substringAfterLast('/')
        return try {
            JsonCodec.decode(Base64.UrlSafe.decode(encoded))
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}
