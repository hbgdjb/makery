package com.dshmobile.modelruntime

import java.util.concurrent.CopyOnWriteArrayList

/** Fan-out point between ModelManager and the Flutter EventChannel. */
class ModelEventBus {
    private val listeners = CopyOnWriteArrayList<(Map<String, Any?>) -> Unit>()

    fun addListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: (Map<String, Any?>) -> Unit) {
        listeners.remove(listener)
    }

    fun emit(type: String, payload: Map<String, Any?> = emptyMap()) {
        val event = LinkedHashMap<String, Any?>(payload.size + 1)
        event["type"] = type
        event.putAll(payload)
        listeners.forEach { listener ->
            runCatching { listener(event) }
                .onFailure { Logs.w("event listener failed: ${it.message}", it) }
        }
    }
}
