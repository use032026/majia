package com.xdjfx.lite

import android.Manifest
import android.app.KeyguardManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private var pendingPermission: MethodChannel.Result? = null
    private val notificationPermission = registerForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        val result = pendingPermission
        pendingPermission = null
        result?.success(granted && reminders.allowed())
    }
    private val documents = DocumentExporter(this)
    private val reminders by lazy { ReminderQueue(applicationContext) }
    private val keyguard by lazy { getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager }
    private var pendingUnlock: MethodChannel.Result? = null
    private var prompt: BiometricPrompt? = null
    private var resumed = false
    private var privacyCover: FrameLayout? = null
    private var verifiedAt: Long? = null
    private var leftActivity = false

    override fun onCreate(savedInstanceState: Bundle?) {
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(false)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        super.onCreate(savedInstanceState)
        // A launcher can show the *live* surface in Overview before it uses
        // a saved task snapshot. Cover both Flutter and its camera preview.
        val iconSize = (resources.displayMetrics.density * 72).toInt()
        val cover = FrameLayout(this).apply {
            setBackgroundColor(ContextCompat.getColor(context, R.color.paper))
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            addView(ImageView(context).apply { setImageResource(R.mipmap.ic_launcher) },
                FrameLayout.LayoutParams(iconSize, iconSize, Gravity.CENTER))
            visibility = View.GONE
        }
        privacyCover = cover
        addContentView(cover, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        reminders.submit { deliverDue() }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xjdfx/device")
            .setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "unlock" -> unlock(call.argument<String>("reason") ?: "XJDFX", result)
            "authorize" -> authorize(result)
            "openPrivacyPolicy" -> {
                val url = (call.arguments as? Map<*, *>)?.get("url") as? String
                result.success(openPrivacyPolicy(url))
            }
            "exportDocument" -> documents.save(call, result)
            "clear" -> reminders.submit(result) { clear() }
            "remind" -> {
                val id = call.argument<String>("id")
                val seconds = call.argument<Number>("time")?.toDouble()
                if (id.isNullOrBlank() || seconds == null || !seconds.isFinite()) {
                    result.success(false)
                    return
                }
                val body = call.argument<String>("body").orEmpty()
                reminders.submit(result) { update(id, (seconds * 1000).toLong(), body) }
            }
            // Android backup/transfer exclusions are declared in the manifest.
            "excludeFromBackup" -> result.success(true)
            else -> result.notImplemented()
        }
    }

    private fun openPrivacyPolicy(url: String?): Boolean {
        if (url != "https://xdjfx1.com/privacy.html?lang=zh" &&
            url != "https://xdjfx1.com/privacy.html?lang=en"
        ) return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    private fun authorize(result: MethodChannel.Result) {
        if (pendingPermission != null || !resumed) {
            result.success(false)
            return
        }
        try {
            reminders.createChannel()
            if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                pendingPermission = result
                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
            } else {
                result.success(reminders.allowed())
            }
        } catch (_: RuntimeException) {
            pendingPermission = null
            result.success(false)
        }
    }

    private fun unlock(reason: String, result: MethodChannel.Result) {
        if (!resumed || pendingUnlock != null || !keyguard.isDeviceSecure || isFinishing) {
            result.success(false)
            return
        }
        pendingUnlock = result
        leftActivity = false
        val biometric = if (Build.VERSION.SDK_INT >= 30) {
            Authenticators.BIOMETRIC_STRONG
        } else {
            // Android 10 and earlier do not support STRONG combined with credentials.
            Authenticators.BIOMETRIC_WEAK
        }
        val allowed = biometric or Authenticators.DEVICE_CREDENTIAL
        try {
            if (BiometricManager.from(this).canAuthenticate(allowed) != BiometricManager.BIOMETRIC_SUCCESS) {
                finishUnlock(false)
                return
            }
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle("XJDFX")
                .setSubtitle(reason)
                .setAllowedAuthenticators(allowed)
                .build()
            val callback = object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    if (pendingUnlock === result) finishUnlock(false)
                }

                override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                    if (pendingUnlock !== result) return
                    if (leftActivity && auth.authenticationType !=
                        BiometricPrompt.AUTHENTICATION_RESULT_TYPE_DEVICE_CREDENTIAL
                    ) {
                        finishUnlock(false)
                        return
                    }
                    verifiedAt = SystemClock.elapsedRealtime()
                    deliverVerification()
                }
            }
            prompt = BiometricPrompt(this, ContextCompat.getMainExecutor(this), callback)
            prompt?.authenticate(info)
        } catch (_: RuntimeException) {
            finishUnlock(false)
        }
    }

    // AndroidX may open a system PIN activity before API 30. Its result can
    // precede onPostResume. Never reveal tickets while this app is hidden.
    private fun deliverVerification() {
        val at = verifiedAt ?: return
        if (resumed) {
            finishUnlock(SystemClock.elapsedRealtime() - at < 2500L &&
                !keyguard.isDeviceLocked && !isFinishing && !isDestroyed)
        }
    }

    private fun finishUnlock(ok: Boolean) {
        val request = pendingUnlock
        pendingUnlock = null
        prompt = null
        verifiedAt = null
        request?.success(ok)
    }

    private fun cancelUnlock() {
        val active = prompt
        finishUnlock(false)
        active?.cancelAuthentication()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        privacyCover?.visibility = if (hasFocus && resumed) View.GONE else View.VISIBLE
    }

    override fun onPostResume() {
        super.onPostResume()
        resumed = true
        if (hasWindowFocus()) privacyCover?.visibility = View.GONE
        deliverVerification()
    }

    override fun onPause() {
        resumed = false
        privacyCover?.visibility = View.VISIBLE
        super.onPause()
    }

    override fun onStop() {
        if (pendingUnlock != null) {
            leftActivity = true
            if (Build.VERSION.SDK_INT >= 30 || verifiedAt != null) cancelUnlock()
        }
        super.onStop()
    }

    override fun onDestroy() {
        documents.close()
        cancelUnlock()
        pendingPermission?.success(false)
        pendingPermission = null
        super.onDestroy()
    }
}
