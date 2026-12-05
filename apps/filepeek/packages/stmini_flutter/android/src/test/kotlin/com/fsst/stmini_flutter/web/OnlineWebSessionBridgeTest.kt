package com.fsst.stmini_flutter.web

import android.content.Context
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [34])
class OnlineWebSessionBridgeTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val home = "https://h5.fixture-domain.com"
    private val other = "https://activity.fixture-domain.net"
    private val auth = """{"token":"synthetic-session","user_id":"fixture-user"}"""

    @Before fun setUp() {
        context.getSharedPreferences("stmini_flutter_storage", Context.MODE_PRIVATE).edit().clear()
            .putString("fixture-auth", auth)
            .putString("fixture-profile", JSONObject().put("user", JSONObject().put("userInfo",
                JSONObject().put("id", "fixture-user")).toString()).toString()).commit()
        configure(mapOf("bridgeOrigins" to listOf(home), "sessionDomainSubstring" to "fixture-domain"))
    }

    private fun configure(security: Map<String, Any?>?) {
        OnlineWebConfiguration.configure(mapOf(
            "authStorageKey" to "fixture-auth",
            "bridgeUserInfoStorage" to mapOf("storageKey" to "fixture-profile", "valueKey" to "user", "nestedKey" to "userInfo"),
            "webSecurity" to security
        ))
    }

    private fun call(method: String, origin: String, params: JSONObject = JSONObject(), documentUrl: String? = origin): JSONObject =
        OnlineWebSessionBridge.handle(context, method, params,
            OnlineWebOrigin.originOfBridgeUrl(origin, true) ?: origin, documentUrl)!!

    @Test fun configuredSubstringAllowsDifferentHostsPortsAndSuffixes() {
        for (origin in listOf(home, other, "https://child.fixture-domain.org", "$home:8443",
                "https://prefix-fixture-domain-suffix.example",
                "https://192.0.2.1/h5.fixture-domain/polymer/common/#/alipay",
                "https://192.0.2.1/h5.%66ixture-domain/polymer/common/")) {
            assertEquals("synthetic-session", call("getToken", origin).getString("data"))
            val user = call("getUserInfo", origin).getJSONObject("data")
            assertEquals("synthetic-session", user.getString("token"))
            assertEquals("fixture-user", user.getString("id"))
        }
    }

    @Test fun unmatchedHostsAndNonHttpsFailWithTheStandardEnvelope() {
        for (origin in listOf("http://activity.fixture-domain.net", "", "javascript:alert(1)",
                "https://unrelated.example", "https://unrelated.example/other-path",
                "https://unrelated.example/#/fixture-domain",
                "https://unrelated.example/?redirect=$home")) {
            for (method in listOf("getToken", "getUserInfo")) {
                val response = call(method, origin)
                assertEquals("0", response.getString("code"))
                assertTrue(response.getJSONObject("data").has("msg"))
            }
        }
    }

    @Test fun currentDocumentMustMatchTheNativeVerifiedOrigin() {
        assertEquals("0", call("getToken", home, documentUrl = "https://192.0.2.1/h5.fixture-domain/").getString("code"))
        assertEquals("0", call("getToken", home, documentUrl = null).getString("code"))
    }

    @Test fun rawStorageRequiresAnExactOriginEvenWhenTheSessionSubstringMatches() {
        assertEquals("1", call("getStorage", home, JSONObject().put("key", "fixture-auth")).getString("code"))
        for (method in listOf("getStorage", "setStorage", "removeStorage")) {
            val response = call(method, other, JSONObject().put("key", "fixture-auth").put("data", "{}"))
            assertEquals("0", response.getString("code"))
        }
        assertEquals("synthetic-session", call("getToken", home).getString("data"))
        configure(mapOf("sessionDomainSubstring" to "fixture-domain"))
        assertEquals("1", call("getToken", other).getString("code"))
        assertEquals("0", call("getStorage", other, JSONObject().put("key", "fixture-auth")).getString("code"))
    }

    @Test fun absentSubstringUsesConfiguredExactOrigins() {
        configure(mapOf("bridgeOrigins" to listOf(home)))
        assertEquals("1", call("getToken", home).getString("code"))
        assertEquals("0", call("getToken", other).getString("code"))
    }

    @Test fun absentOriginPolicyRejectsSessionAndStorageAccess() {
        configure(null)
        val params = JSONObject().put("key", "fixture-auth").put("data", "{}")
        for (method in listOf("getUserInfo", "getToken", "setStorage", "getStorage", "removeStorage")) {
            assertEquals("0", call(method, home, params).getString("code"))
        }
    }

    @Test fun invalidSubstringFailsClosedAndReplacementConfigurationIsRespected() {
        for (invalid in listOf<Any?>("", "  ", 7, null)) {
            configure(mapOf("bridgeOrigins" to listOf(home), "sessionDomainSubstring" to invalid))
            assertEquals("0", call("getToken", home).getString("code"))
        }
        configure(mapOf("sessionDomainSubstring" to " OTHER-CONFIG "))
        assertEquals("1", call("getToken", "https://api.other-config.example").getString("code"))
        assertEquals("0", call("getToken", home).getString("code"))
    }
}
