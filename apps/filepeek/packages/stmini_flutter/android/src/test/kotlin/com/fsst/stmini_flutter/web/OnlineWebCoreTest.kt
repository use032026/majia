package com.fsst.stmini_flutter.web

import android.net.Uri
import android.webkit.WebView
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.ScriptHandler
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.EventChannel
import org.junit.Before
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows
import org.robolectric.annotation.Config

/** The web-only security boundary must stay executable without Mini runtime tests. */
@RunWith(RobolectricTestRunner::class)
@Config(
    manifest = Config.NONE, sdk = [34],
    shadows = [BridgeWebViewCompatShadow::class, BridgeWebViewFeatureShadow::class]
)
class OnlineWebCoreTest {
    @Before
    fun resetBridgeApi() {
        BridgeWebViewCompatShadow.listeners.clear()
        BridgeWebViewCompatShadow.frameScripts.clear()
        BridgeWebViewCompatShadow.addCount = 0
        BridgeWebViewCompatShadow.removeCount = 0
        BridgeWebViewCompatShadow.failInstall = false
        BridgeWebViewFeatureShadow.supported = true
        BridgeWebViewFeatureShadow.documentStart = false
    }

    @Test
    fun frameScriptFollowsTheListenerAndRequiresAnExactTrustedHttpsOrigin() {
        val origin = "https://host.example"
        val previous = OnlineWebConfiguration.context()
        fun install(url: String) {
            val core = OnlineWebCore(ReplyWebView())
            core.installExactOriginBridge(url, false, { _, _ -> }, { error("unavailable") })
        }
        try {
            OnlineWebConfiguration.configure(mapOf(
                "webSecurity" to mapOf("bridgeOrigins" to listOf(origin)),
                "sameOriginFrameScript" to "hostScript()"
            ))
            install("$origin/wrapper") // No document-start support.
            BridgeWebViewFeatureShadow.documentStart = true
            install("$origin.evil.example/wrapper")
            install("$origin:8443/wrapper")
            assertTrue(BridgeWebViewCompatShadow.frameScripts.isEmpty())
            install("$origin/wrapper")
            assertEquals(listOf("hostScript()" to setOf(origin)), BridgeWebViewCompatShadow.frameScripts)
        } finally {
            OnlineWebConfiguration.configure(previous)
        }
    }

    private class ReplyWebView : WebView(RuntimeEnvironment.getApplication()) {
        val scripts = mutableListOf<String>()
        var capture: android.webkit.ValueCallback<String>? = null
        override fun post(action: Runnable): Boolean = android.os.Handler(android.os.Looper.getMainLooper()).post(action)
        override fun evaluateJavascript(script: String, callback: android.webkit.ValueCallback<String>?) {
            scripts += script
            if (callback != null) capture = callback
        }
    }

    @Test
    fun asynchronousRepliesKeepOriginalDocumentAndRecheckTheFinalUiTurn() {
        val view = ReplyWebView()
        val core = OnlineWebCore(view)
        view.loadUrl("https://a.example/page")
        core.installExactOriginBridge(view.url, false, { _, _ -> }, {})
        var owner = true
        fun capture(): (String) -> Unit {
            var delivery: ((String) -> Unit)? = null
            core.captureReply({ owner }) { delivery = it }
            view.capture!!.onReceiveValue("\"document-one\"")
            return delivery!!
        }
        val valid = capture()
        val before = view.scripts.size
        valid("{\"code\":\"1\"}")
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(before + 1, view.scripts.size)
        assertTrue(view.scripts.last().contains("window.__stminiReplyDocument===\"document-one\""))
        val stale = capture()
        stale("{}") // queued before same-URL reload; must be checked in post.
        core.invalidateReplies()
        val after = view.scripts.size
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(after, view.scripts.size)
        val closed = capture()
        owner = false
        closed("{}")
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(after + 1, view.scripts.size) // only capture, no callback
        owner = true
        val changedUrl = capture()
        view.loadUrl("https://b.example/page")
        val navigationCount = view.scripts.size
        changedUrl("{}")
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(navigationCount, view.scripts.size)
        core.releaseBridge()
        view.destroy()
    }

    @Test
    fun originalActivityBridgeKeepsFlutterReplyBoundToItsDocumentAndEngine() = runActivityReplyScenario()

    private fun runActivityReplyScenario() {
        val messenger = object : io.flutter.plugin.common.BinaryMessenger {
            override fun send(channel: String, message: java.nio.ByteBuffer?) = Unit
            override fun send(channel: String, message: java.nio.ByteBuffer?, callback: io.flutter.plugin.common.BinaryMessenger.BinaryReply?) = Unit
            override fun setMessageHandler(channel: String, handler: io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler?) = Unit
        }
        val pending = mutableListOf<io.flutter.plugin.common.MethodChannel.Result>()
        val channel = object : io.flutter.plugin.common.MethodChannel(messenger, "test") {
            override fun invokeMethod(method: String, arguments: Any?, callback: Result?) {
                assertEquals("webBridgeRequest", method)
                pending += callback!!
            }
        }
        OnlineWebHostBridge.attach(channel)
        val context = RuntimeEnvironment.getApplication()
        val controller = Robolectric.buildActivity(OnlineWebActivity::class.java,
            OnlineWebActivity.intent(context, "https://host.example/start", null, true)).setup()
        val activity = controller.get()
        val original = BridgeWebViewCompatShadow.listeners.keys.single()
        val view = ReplyWebView()
        view.loadUrl("https://host.example/start")
        val core = OnlineWebCore(view)
        core.installExactOriginBridge(view.url, false, { _, _ -> }, {})
        OnlineWebActivity::class.java.getDeclaredField("webView").apply { isAccessible = true }.set(activity, view)
        OnlineWebActivity::class.java.getDeclaredField("core").apply { isAccessible = true }.set(activity, core)
        val webViewClient = original.webViewClient
        fun request(method: String = "hostProbe") {
            sendMessage(original, "https://host.example", payload = """{"method":"$method","params":{"methodId":"id-one"}}""")
            view.capture!!.onReceiveValue("\"original-document\"")
            Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        }
        request()
        assertEquals(1, pending.size)
        pending.removeAt(0).success(mapOf("code" to "1", "data" to mapOf("ok" to true)))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertTrue(view.scripts.last().contains("CMSJsCallBack"))
        assertTrue(view.scripts.last().contains("id-one"))
        request()
        webViewClient.onPageStarted(view, view.url, null) // same-URL navigation in the current WebView
        val count = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(count, view.scripts.size)
        request()
        OnlineWebHostBridge.detach(channel)
        OnlineWebHostBridge.attach(channel) // same channel object, new owner
        val reattached = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(reattached, view.scripts.size)
        request()
        activity.deliverSessionChanged("changed")
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        val sessionCount = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(sessionCount, view.scripts.size) // session message already counted
        request()
        pending.removeAt(0).success(mapOf("code" to "1")) // terminal JS is now queued
        webViewClient.onPageStarted(view, view.url, null)
        val queued = view.scripts.size
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(queued, view.scripts.size)
        request()
        view.loadUrl("https://other.example/next")
        val crossUrl = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(crossUrl, view.scripts.size)
        view.loadUrl("https://host.example/start")
        request()
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertTrue(view.scripts.last().contains("CMSJsCallBack")) // new current positive
        request("web_notifySessionChanged")
        OnlineWebConfiguration.invalidateSession()
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertTrue(view.scripts.last().contains("web_notifySessionChanged"))
        request("web_notifySessionChanged")
        OnlineWebConfiguration.configure(emptyMap())
        val replacedContext = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(replacedContext, view.scripts.size)
        request()
        activity.finish()
        val closed = view.scripts.size
        pending.removeAt(0).success(mapOf("code" to "1"))
        Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
        assertEquals(closed, view.scripts.size)
        OnlineWebHostBridge.detach(channel)
        controller.pause().stop().destroy()
    }

    private fun sendMessage(view: WebView, source: String, mainFrame: Boolean = true, payload: String = "probe") {
        BridgeWebViewCompatShadow.listeners.getValue(view).onPostMessage(
            view, WebMessageCompat(payload), Uri.parse(source), mainFrame,
            object : JavaScriptReplyProxy() {
                override fun postMessage(message: String) = Unit
                override fun postMessage(message: ByteArray) = Unit
            }
        )
    }

    @Test
    fun messagesSurviveCommitsWithoutReplacingTheInjectedChannel() {
        val view = WebView(RuntimeEnvironment.getApplication())
        val core = OnlineWebCore(view)
        val received = mutableListOf<String>()
        core.installExactOriginBridge("https://a.example", false, { _, origin -> received += origin }, {})
        view.loadUrl("https://a.example/one")
        repeat(100) {
            core.onTopLevelPageCommit("https://a.example/one")
            sendMessage(view, "https://a.example")
        }
        view.loadUrl("https://b.example/two")
        sendMessage(view, "https://a.example")
        sendMessage(view, "https://b.example")
        assertEquals(100, received.size)
        core.onTopLevelPageCommit("https://b.example/two")
        sendMessage(view, "https://a.example")
        sendMessage(view, "https://b.example", mainFrame = false)
        sendMessage(view, "https://b.example")
        assertEquals(101, received.size)
        assertEquals("https://b.example", received.last())
        assertEquals(1, BridgeWebViewCompatShadow.addCount)
        assertEquals(0, BridgeWebViewCompatShadow.removeCount)
        core.releaseBridge()
        view.destroy()
    }

    @Test
    fun replacementDocumentUsesItsCurrentHandlerAndHttpPermission() {
        val view = WebView(RuntimeEnvironment.getApplication())
        val core = OnlineWebCore(view)
        var oldMessages = 0
        var newMessages = 0
        core.installExactOriginBridge("https://a.example", false, { _, _ -> oldMessages++ }, {})
        view.loadUrl("https://a.example")
        sendMessage(view, "https://a.example")
        core.clearExactOriginBridge()
        sendMessage(view, "https://a.example")
        core.installExactOriginBridge("http://b.example", true, { _, _ -> newMessages++ }, {})
        sendMessage(view, "https://a.example")
        view.loadUrl("http://b.example")
        core.onTopLevelPageCommit("http://b.example")
        sendMessage(view, "http://b.example")
        assertEquals(1, oldMessages)
        assertEquals(1, newMessages)
        core.installExactOriginBridge("http://b.example", false, { _, _ -> newMessages++ }, {})
        core.onTopLevelPageCommit("http://b.example")
        sendMessage(view, "http://b.example")
        assertEquals(1, newMessages)
        assertEquals(1, BridgeWebViewCompatShadow.addCount)
        assertEquals(0, BridgeWebViewCompatShadow.removeCount)
        core.releaseBridge()
        view.destroy()
    }

    @Test
    fun releaseRevokesLateMessagesWithoutAffectingAnotherWebView() {
        val first = WebView(RuntimeEnvironment.getApplication())
        val second = WebView(RuntimeEnvironment.getApplication())
        val firstCore = OnlineWebCore(first)
        val secondCore = OnlineWebCore(second)
        var firstMessages = 0
        var secondMessages = 0
        firstCore.installExactOriginBridge("https://a.example", false, { _, _ -> firstMessages++ }, {})
        secondCore.installExactOriginBridge("https://b.example", false, { _, _ -> secondMessages++ }, {})
        first.loadUrl("https://a.example")
        second.loadUrl("https://b.example")
        firstCore.releaseBridge()
        firstCore.releaseBridge()
        // 模拟移除前已排队的回调，测试替身有意保留旧监听引用。
        sendMessage(first, "https://a.example")
        sendMessage(second, "https://a.example")
        sendMessage(second, "https://b.example")
        assertEquals(0, firstMessages)
        assertEquals(1, secondMessages)
        assertEquals(1, BridgeWebViewCompatShadow.removeCount)
        secondCore.releaseBridge()
        first.destroy()
        second.destroy()
    }

    @Test
    fun unavailableBridgeLeavesNoAuthorityAndReportsFailureOncePerRequest() {
        val view = WebView(RuntimeEnvironment.getApplication())
        val core = OnlineWebCore(view)
        var unavailable = 0
        BridgeWebViewFeatureShadow.supported = false
        assertEquals(null, core.installExactOriginBridge("https://a.example", false, { _, _ -> error("不应接收消息") }, { unavailable++ }))
        assertEquals(0, BridgeWebViewCompatShadow.addCount)
        BridgeWebViewFeatureShadow.supported = true
        BridgeWebViewCompatShadow.failInstall = true
        assertEquals(null, core.installExactOriginBridge("https://a.example", false, { _, _ -> error("不应接收消息") }, { unavailable++ }))
        core.onTopLevelPageCommit("https://a.example")
        assertEquals(2, unavailable)
        assertEquals(1, BridgeWebViewCompatShadow.addCount)
        core.releaseBridge()
        assertEquals(0, BridgeWebViewCompatShadow.removeCount)
        view.destroy()
    }

    @Test
    fun topLevelCurrentDocumentAndMainFrameAreRequired() {
        val gate = OnlineWebCore.ExactMainFrameOriginGate("https://help.example/start")

        assertTrue(gate.accepts(Uri.parse("https://help.example/path"), true))
        assertFalse(gate.accepts(Uri.parse("https://help.example/frame"), false))
        assertFalse(gate.accepts(Uri.parse("https://third.example/page"), true))
    }

    @Test
    fun redirectGetsBridgeAfterItsTopLevelDocumentCommits() {
        val gate = OnlineWebCore.ExactMainFrameOriginGate("https://login.example/start")

        assertTrue(gate.accepts(Uri.parse("https://login.example/start"), true))
        gate.onTopLevelCommit("https://help.example/callback?state=ok")
        assertEquals("https://help.example", gate.originForTest())
        assertTrue(gate.accepts(Uri.parse("https://help.example/callback"), true))
    }

    @Test
    fun forwardedOriginIsNormalizedWithoutPathQueryOrDefaultPort() {
        val gate = OnlineWebCore.ExactMainFrameOriginGate("https://HELP.example:443/start?token=private")
        assertEquals("https://help.example", gate.currentOrigin())

        gate.onTopLevelCommit("https://HELP.example:8443/next?token=private")
        assertEquals("https://help.example:8443", gate.currentOrigin())
        val customPortGate = OnlineWebCore.ExactMainFrameOriginGate(
            "https://HELP.example:8443/start?token=private"
        )
        assertEquals("https://help.example:8443", customPortGate.currentOrigin())
    }

    @Test
    fun thirdPartyRedirectGetsItsOwnTopLevelBridgeAuthority() {
        val gate = OnlineWebCore.ExactMainFrameOriginGate("https://help.example/start")

        gate.onTopLevelCommit("https://third.example/oauth")
        assertEquals("https://third.example", gate.originForTest())
        assertTrue(gate.accepts(Uri.parse("https://third.example/oauth"), true))
        assertFalse(gate.accepts(Uri.parse("https://help.example/frame"), false))
    }

    @Test
    fun callbackEnvelopeKeepsSuccessAndFailurePayloadsInData() {
        val success = OnlineWebCore.CmsJsCallback.response("getUserInfo", "call-1")
        success.getJSONObject("data").put("id", "42")
        assertEquals("1", success.getString("code"))
        assertEquals("42", success.getJSONObject("data").getString("id"))

        OnlineWebCore.CmsJsCallback.fail(success, "当前页面未获宿主 Bridge 授权", "bridge_not_allowed")
        assertEquals("0", success.getString("code"))
        assertEquals("当前页面未获宿主 Bridge 授权", success.getJSONObject("data").getString("msg"))
        assertEquals("bridge_not_allowed", success.getJSONObject("data").getString("errorCode"))
    }

    @Test
    fun browserBackConsumesOnlyWebHistorySoContainerCanCloseAnExhaustedPage() {
        val webView = WebView(RuntimeEnvironment.getApplication())
        val core = OnlineWebCore(webView)
        val shadow = Shadows.shadowOf(webView)

        shadow.setCanGoBack(true)
        assertTrue(core.goBackIfPossible())
        assertEquals(1, shadow.goBackInvocations)

        shadow.setCanGoBack(false)
        assertFalse(core.goBackIfPossible())
    }

    @Test
    fun iframeNavigationIsAllowedWhileItsBridgeMessageRemainsRejected() {
        val iframe = Uri.parse("https://trusted.example/frame")
        assertFalse(OnlineWebCore.NavigationPolicy.blocks(iframe, isMainFrame = false, allowInsecureHttpNavigation = false))
        val gate = OnlineWebCore.ExactMainFrameOriginGate("https://trusted.example/root")
        assertFalse(gate.accepts(iframe, isMainFrame = false))
    }

    @Test
    fun httpTopLevelNavigationAndBridgeRequireHostOptIn() {
        val httpPage = Uri.parse("http://192.168.111.11:3000/")
        assertTrue(OnlineWebCore.NavigationPolicy.blocks(
            httpPage, isMainFrame = true, allowInsecureHttpNavigation = false
        ))
        assertFalse(OnlineWebCore.NavigationPolicy.blocks(
            httpPage, isMainFrame = true, allowInsecureHttpNavigation = true
        ))

        val gate = OnlineWebCore.ExactMainFrameOriginGate(httpPage.toString())
        assertEquals(null, gate.currentOrigin())
        assertFalse(gate.accepts(httpPage, isMainFrame = true))

        val optedInGate = OnlineWebCore.ExactMainFrameOriginGate(httpPage.toString(), true)
        assertEquals("http://192.168.111.11:3000", optedInGate.currentOrigin())
        assertTrue(optedInGate.accepts(httpPage, isMainFrame = true))
    }

    @Test
    fun pageWillAppearIsDeferredUntilFirstCommitThenRepeatedOnlyOnVisibleResume() {
        val lifecycle = OnlineWebVisibilityLifecycle()
        assertFalse(lifecycle.onResume())
        assertTrue(lifecycle.onPageCommitted()) // first visible document
        lifecycle.onPause()
        assertFalse(lifecycle.onPageCommitted()) // covered native login reload
        assertTrue(lifecycle.onResume()) // returning from native login

        lifecycle.onNewDocument()
        assertFalse(lifecycle.onResume()) // replacement B waits for its commit
        assertTrue(lifecycle.onPageCommitted())
        lifecycle.release()
        assertFalse(lifecycle.onResume()) // destruction never sends an event
        assertFalse(lifecycle.onPageCommitted())
    }

    @Test
    fun navigationBarUsesDpConversion() {
        assertEquals(56, OnlineWebActivity.navigationBarSizePx(1f))
        assertEquals(112, OnlineWebActivity.navigationBarSizePx(2f))
        assertEquals(140, OnlineWebActivity.navigationBarSizePx(2.5f))
    }

    @Test
    fun systemNewIntentReplacesUrlAndTitle() {
        val context = RuntimeEnvironment.getApplication()
        val first = OnlineWebActivity.intent(
            context, "https://a.example/one", "A", true
        )
        val controller = Robolectric.buildActivity(OnlineWebActivity::class.java, first).create().start().resume()
        val second = OnlineWebActivity.intent(
            context, "https://b.example/two", "B", false
        )
        controller.newIntent(second)
        val activity = controller.get()
        assertEquals("https://b.example/two", activity.loadedUrlForTest)
        assertEquals("B", activity.loadedTitleForTest)
        controller.pause().stop().destroy()
    }

    @Test
    fun webActivityRestoredFromAnEarlierProcessFinishesWithoutLoading() {
        val context = RuntimeEnvironment.getApplication()
        val stale = OnlineWebActivity.intent(context, "https://host.example/start", null, false)
            .putExtra("stmini.onlineWeb.processToken", "previous-process")
        val controller = Robolectric.buildActivity(OnlineWebActivity::class.java, stale).create()
        assertTrue(controller.get().isFinishing)
        assertEquals(null, controller.get().loadedUrlForTest)
        assertEquals(0, BridgeWebViewCompatShadow.addCount)
        controller.destroy()
    }

    @Test
    fun closingChildDoesNotReportThatTheWebStackClosed() {
        val context = RuntimeEnvironment.getApplication()
        val events = mutableListOf<Any?>()
        OnlineWebEvents.attach(object : EventChannel.EventSink {
            override fun success(event: Any?) { events += (event as Map<*, *>)["name"] }
            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = Unit
            override fun endOfStream() = Unit
        })
        try {
            val home = OnlineWebActivity.intent(context, "https://host.example/home", null, false)
            val root = Robolectric.buildActivity(OnlineWebActivity::class.java, home).setup()
            val child = OnlineWebActivity.intent(context, "https://host.example/login", null, false)
            root.pause()
            Robolectric.buildActivity(OnlineWebActivity::class.java, child).setup().pause().stop().destroy()
            assertTrue(events.isEmpty())
            root.resume().pause().stop().destroy()
            assertEquals(listOf("web_closed"), events)
        } finally {
            OnlineWebEvents.attach(null)
        }
    }
}

/** 仅替代平台注册 API；权限校验和回调处理执行真实 Core。 */
@Implements(value = WebViewCompat::class, isInAndroidSdk = false)
class BridgeWebViewCompatShadow {
    companion object {
        val listeners = mutableMapOf<WebView, WebViewCompat.WebMessageListener>()
        val frameScripts = mutableListOf<Pair<String, Set<String>>>()
        var addCount = 0
        var removeCount = 0
        var failInstall = false

        @JvmStatic
        @Implementation
        fun addDocumentStartJavaScript(view: WebView, script: String, rules: Set<String>): ScriptHandler {
            check(listeners.containsKey(view))
            frameScripts += script to rules
            return ScriptHandler {}
        }

        @JvmStatic
        @Implementation
        fun addWebMessageListener(view: WebView, name: String, rules: Set<String>, listener: WebViewCompat.WebMessageListener) {
            check(name == OnlineWebCore.MESSAGE_CHANNEL && rules == setOf("*"))
            addCount++
            if (failInstall) error("模拟安装失败")
            listeners[view] = listener
        }

        @JvmStatic
        @Implementation
        fun removeWebMessageListener(view: WebView, name: String) {
            check(name == OnlineWebCore.MESSAGE_CHANNEL && listeners.containsKey(view))
            removeCount++
        }
    }
}

@Implements(value = WebViewFeature::class, isInAndroidSdk = false)
class BridgeWebViewFeatureShadow {
    companion object {
        var supported = true
        var documentStart = false

        @JvmStatic
        @Implementation
        fun isFeatureSupported(feature: String): Boolean =
            (feature == WebViewFeature.WEB_MESSAGE_LISTENER && supported) ||
                (feature == WebViewFeature.DOCUMENT_START_SCRIPT && documentStart)
    }
}
