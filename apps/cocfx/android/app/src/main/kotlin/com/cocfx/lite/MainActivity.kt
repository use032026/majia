package com.cocfx.lite

import android.content.Intent
import android.hardware.biometrics.BiometricManager.Authenticators
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var device: MethodChannel
    private lateinit var reports: Reports
    private lateinit var reminders: Reminders
    private lateinit var documents: DocumentTransfer
    private var mask = true
    private var locked = false
    private var authentication: CancellationSignal? = null
    private var authResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        reports = Reports(this, messenger)
        reminders = Reminders(this)
        documents = DocumentTransfer(this)
        device = MethodChannel(messenger, "cocfx/device")
        device.setMethodCallHandler(::handle)
        protectPreview()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "mask" -> {
                locked = call.argument<Boolean>("lock") == true
                mask = locked || call.argument<Boolean>("mask") != false
                protectPreview()
                reminders.setLocked(locked)
                result.success(null)
            }
            "authenticate" -> authenticate(call.arguments as? String, result)
            "reminders" -> reminders.update(call, result)
            "clearDelivered" -> {
                reminders.clearDelivered()
                result.success(null)
            }
            // This policy applies to the app's private storage via the manifest.
            "exclude" -> result.success(
                applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_ALLOW_BACKUP == 0
            )
            "export", "import" -> documents.start(call, result)
            else -> result.notImplemented()
        }
    }

    private fun protectPreview() {
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!mask)
        // Earlier releases lack a separate setting for the overview snapshot.
        if (locked || (mask && Build.VERSION.SDK_INT < 33)) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    private fun authenticate(title: String?, result: MethodChannel.Result) {
        if (title.isNullOrBlank() || authentication != null || isFinishing) {
            result.success(false)
            return
        }
        val signal = CancellationSignal()
        authResult = result
        authentication = signal
        try {
            val prompt = BiometricPrompt.Builder(this)
                .setTitle(title)
                .setAllowedAuthenticators(Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL)
                .build()
            prompt.authenticate(signal, mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(value: BiometricPrompt.AuthenticationResult) {
                    if (authentication === signal) finishAuthentication(true)
                }
                override fun onAuthenticationError(code: Int, message: CharSequence) {
                    if (authentication === signal) finishAuthentication(false)
                }
            })
        } catch (_: RuntimeException) {
            finishAuthentication(false)
        }
    }

    private fun finishAuthentication(ok: Boolean) {
        val result = authResult
        authResult = null
        authentication = null
        result?.success(ok)
    }

    @Deprecated("FlutterActivity dispatches plugin results through this API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!documents.handle(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (!reminders.onRequestPermissionsResult(requestCode, grantResults)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    override fun onPause() {
        if (::reports.isInitialized) reports.onBackground(mask)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        authentication?.cancel()
        finishAuthentication(false)
        device.setMethodCallHandler(null)
        documents.dispose()
        reminders.dispose()
        reports.dispose()
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
