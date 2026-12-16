package de.codivo.wearableconnectivity

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.longOrNull

/**
 * Maps of JSON values (Boolean, Int/Long, Double, String, List, Map with String keys) to UTF-8 JSON
 * and back. Numbers written with a fraction or exponent decode as Double (`1.0` stays a Double),
 * all others as Long. `null` values are rejected, matching the platform interface.
 */
internal object JsonCodec {
    fun encode(map: Map<String, Any?>): ByteArray = toElement(map).toString().encodeToByteArray()

    /** Throws [IllegalArgumentException] if [bytes] is not a JSON object. */
    @Suppress("UNCHECKED_CAST")
    fun decode(bytes: ByteArray): Map<String, Any> {
        val element = try {
            Json.parseToJsonElement(bytes.decodeToString())
        } catch (e: SerializationException) {
            throw IllegalArgumentException("Invalid JSON: ${e.message}", e)
        }
        require(element is JsonObject) { "Expected a JSON object" }
        return fromElement(element) as Map<String, Any>
    }

    private fun toElement(value: Any?): JsonElement = when (value) {
        null -> throw IllegalArgumentException("null values are not supported")
        is String -> JsonPrimitive(value)
        is Boolean -> JsonPrimitive(value)
        is Int, is Long, is Short, is Byte -> JsonPrimitive((value as Number).toLong())
        is Double, is Float -> (value as Number).toDouble().let {
            require(it.isFinite()) { "$it is not a JSON number" }
            JsonPrimitive(it)
        }
        is Map<*, *> -> JsonObject(value.entries.associate { (key, item) ->
            require(key is String) { "Map keys must be strings, got $key" }
            key to toElement(item)
        })
        is List<*> -> JsonArray(value.map(::toElement))
        else -> throw IllegalArgumentException("Unsupported value type ${value::class.java.name}")
    }

    private fun fromElement(element: JsonElement): Any? = when (element) {
        JsonNull -> null
        is JsonObject -> buildMap {
            for ((key, item) in element) fromElement(item)?.let { put(key, it) }
        }
        is JsonArray -> element.mapNotNull(::fromElement)
        is JsonPrimitive -> when {
            element.isString -> element.content
            element.booleanOrNull != null -> element.booleanOrNull
            element.content.any { it == '.' || it == 'e' || it == 'E' } -> element.content.toDouble()
            else -> element.longOrNull ?: element.content.toDouble()
        }
    }
}
