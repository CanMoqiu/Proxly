package top.canmoqiu.proxly

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val windowEnterWaiters = mutableListOf<MethodChannel.Result>()
    private val windowEnterFallback = Runnable { finishWindowEnter() }
    private var windowEntered = false
    private var appChannel: MethodChannel? = null
    private val windowAnimationScale by lazy {
        try {
            maxOf(
                Settings.Global.getFloat(contentResolver, Settings.Global.WINDOW_ANIMATION_SCALE, 1f),
                Settings.Global.getFloat(contentResolver, Settings.Global.TRANSITION_ANIMATION_SCALE, 1f)
            ).takeIf { it.isFinite() && it >= 0f } ?: 1f
        } catch (_: SecurityException) {
            1f
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "proxly/app")
        appChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "restartApp" -> {
                    restartApp()
                    result.success(null)
                }
                "waitForWindowEnter" -> {
                    if (!windowEntered && windowAnimationScale == 0f) finishWindowEnter()
                    if (windowEntered) {
                        result.success(null)
                    } else {
                        windowEnterWaiters.add(result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onEnterAnimationComplete() {
        super.onEnterAnimationComplete()
        finishWindowEnter()
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        if (!windowEntered) {
            // A visible Flutter splash must not wait indefinitely for an OEM transition callback.
            val timeout = (1500L * windowAnimationScale.coerceIn(1f, 10f)).toLong()
            mainHandler.postDelayed(windowEnterFallback, timeout)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        finishWindowEnter()
        appChannel?.setMethodCallHandler(null)
        appChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun finishWindowEnter() {
        mainHandler.removeCallbacks(windowEnterFallback)
        if (windowEntered) return
        windowEntered = true
        windowEnterWaiters.forEach { it.success(null) }
        windowEnterWaiters.clear()
    }

    private fun restartApp() {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?.apply {
                addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(android.content.Intent.FLAG_ACTIVITY_CLEAR_TASK)
            }

        if (launchIntent != null) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                1001,
                launchIntent,
                PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarmManager.set(
                AlarmManager.RTC,
                System.currentTimeMillis() + 350L,
                pendingIntent
            )
        }

        finishAndRemoveTask()
        exitProcess(0)
    }
}
