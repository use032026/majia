package com.fsst.stmini_flutter.web

/** Web-only host configuration shared by the full and trimmed runtimes. */
internal object OnlineWebConfiguration {
    @Volatile private var allowInsecureHttpNavigation = false
    @Volatile var epoch = 0L
        private set
    @Volatile var contextEpoch = 0L
        private set
    @Volatile private var bridgeContext: Map<String, Any?> = emptyMap()

    fun configure(context: Map<String, Any?>?) {
        epoch++
        contextEpoch++
        bridgeContext = context?.toMap().orEmpty()
        @Suppress("UNCHECKED_CAST")
        val security = context?.get("webSecurity") as? Map<String, Any?>
        allowInsecureHttpNavigation = security?.get("allowInsecureHTTP") as? Boolean ?: false
    }

    fun invalidateSession() { epoch++ }

    fun allowsInsecureHttpNavigation(): Boolean = allowInsecureHttpNavigation
    fun context(): Map<String, Any?> = bridgeContext
}
