package com.tripcost.lite

import android.os.Handler
import android.os.Looper
import android.webkit.WebView
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.Navigation
import androidx.webkit.NavigationListener
import androidx.webkit.ScriptHandler
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebNavigationClient
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.net.URI

@androidx.annotation.OptIn(markerClass = [WebNavigationClient.ExperimentalNavigationCallback::class])
internal class BusinessWebViewBridge(private val engine: FlutterEngine) {
    private val messenger = engine.dartExecutor.binaryMessenger
    private val channel = MethodChannel(messenger, CHANNEL)
    private val attachments = mutableMapOf<Long, Attachment>()
    private val handler = Handler(Looper.getMainLooper())

    private class Attachment(
        val view: WebView,
        val script: ScriptHandler,
        val document: DocumentTracker?,
    )

    private class DocumentTracker : NavigationListener {
        private var pending: Navigation? = null
        private var committed: String? = null
        var revision = 0
            private set
        val url: String? get() = if (pending == null) committed else null

        override fun onNavigationStarted(navigation: Navigation) {
            if (navigation.isSameDocument) return
            pending = navigation
            revision++
        }

        override fun onNavigationCompleted(navigation: Navigation) {
            if (navigation.isSameDocument) return
            if (navigation.didCommit()) {
                committed = if (navigation.didCommitErrorPage()) null else navigation.url
            }
            if (pending === navigation) pending = null
            revision++
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.argument<Number>("id")?.toLong()
            when (call.method) {
                "attach" -> {
                    val origin = call.argument<String>("origin")
                    val script = call.argument<String>("script")
                    val waitForDocument = call.argument<Boolean>("waitForDocument") == true
                    result.success(
                        id != null && origin != null && script != null &&
                            attach(id, origin, script, waitForDocument),
                    )
                }
                "detach" -> {
                    if (id != null) detach(id)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun attach(id: Long, origin: String, script: String, waitForDocument: Boolean): Boolean {
        if (id < 0 || originOf(origin) != origin || script.isBlank() ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) return false

        val view = WebViewFlutterAndroidExternalApi.getWebView(engine, id) ?: return false
        val pageChannel = MethodChannel(messenger, "$CHANNEL/$id")
        val origins = setOf(origin)
        detach(id)
        val document = observeDocument(view)
        return try {
            WebViewCompat.addWebMessageListener(view, LISTENER, origins) listener@{
                sourceView, message, sourceOrigin, isMainFrame, replyProxy ->
                val attachment = attachments[id] ?: return@listener
                if (attachment.view !== sourceView || !isMainFrame ||
                    originOf(sourceOrigin.toString()) != origin ||
                    message.type != WebMessageCompat.TYPE_STRING
                ) return@listener

                val envelope = message.data ?: return@listener
                val deliver = Runnable {
                    val webViewUrl = sourceView.url ?: return@Runnable
                    if (attachments[id] === attachment && originOf(webViewUrl) == origin) {
                        relay(id, attachment, pageChannel, origin, webViewUrl, envelope, replyProxy)
                    }
                }
                val hasCurrentOrigin = sourceView.url?.let(::originOf) == origin
                if (waitForDocument && (!hasCurrentOrigin || (document != null && document.url == null))) {
                    // A page's first request can race the WebView commit callback.
                    handler.postDelayed(deliver, DOCUMENT_RETRY_MS)
                } else {
                    deliver.run()
                }
            }
            val scriptHandler = WebViewCompat.addDocumentStartJavaScript(view, script, origins)
            attachments[id] = Attachment(view, scriptHandler, document)
            true
        } catch (_: RuntimeException) {
            runCatching { WebViewCompat.removeWebMessageListener(view, LISTENER) }
            stopObservingDocument(view, document)
            false
        }
    }

    private fun relay(
        id: Long,
        attachment: Attachment,
        pageChannel: MethodChannel,
        origin: String,
        webViewUrl: String,
        envelope: String,
        replyProxy: JavaScriptReplyProxy,
    ) {
        val documentRevision = attachment.document?.revision
        pageChannel.invokeMethod(
            "message",
            mapOf(
                "origin" to origin,
                "webViewUrl" to webViewUrl,
                "envelope" to envelope,
                "hasDocumentTracking" to (attachment.document != null),
                "documentUrl" to attachment.document?.url,
                "packageName" to attachment.view.context.packageName,
            ),
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result is String && attachments[id] === attachment &&
                        attachment.view.url == webViewUrl &&
                        attachment.document?.revision == documentRevision
                    ) {
                        runCatching { replyProxy.postMessage(result) }
                    }
                }

                override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {}

                override fun notImplemented() {}
            },
        )
    }

    private fun detach(id: Long) {
        val attachment = attachments.remove(id) ?: return
        stopObservingDocument(attachment.view, attachment.document)
        runCatching { attachment.script.remove() }
        runCatching { WebViewCompat.removeWebMessageListener(attachment.view, LISTENER) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        handler.removeCallbacksAndMessages(null)
        attachments.keys.toList().forEach(::detach)
    }

    private fun observeDocument(view: WebView): DocumentTracker? {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.NAVIGATION_LISTENER_V1)) return null
        val listener = DocumentTracker()
        return runCatching {
            WebViewCompat.addNavigationListener(view, listener)
            listener
        }.getOrNull()
    }

    private fun stopObservingDocument(view: WebView, listener: DocumentTracker?) {
        if (listener != null) runCatching { WebViewCompat.removeNavigationListener(view, listener) }
    }

    private fun originOf(value: String): String? {
        val uri = runCatching { URI(value) }.getOrNull() ?: return null
        val scheme = uri.scheme?.lowercase() ?: return null
        val host = uri.host?.lowercase() ?: return null
        if (uri.rawUserInfo != null || (scheme != "https" && scheme != "http")) return null
        val defaultPort = if (scheme == "https") 443 else 80
        val port = if (uri.port == -1 || uri.port == defaultPort) "" else ":${uri.port}"
        return "$scheme://$host$port"
    }

    private companion object {
        const val CHANNEL = "s86/business_webview"
        const val LISTENER = "S86BusinessBridge"
        const val DOCUMENT_RETRY_MS = 80L
    }
}
