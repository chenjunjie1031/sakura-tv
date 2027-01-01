package com.sakuratv.sakura_tv

import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.sakuratv/mobile_device"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        configureEdgeToEdgeWindow()
    }

    private fun configureEdgeToEdgeWindow() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val lp = window.attributes
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            window.attributes = lp
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
        }
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.isAppearanceLightStatusBars = false
        controller.isAppearanceLightNavigationBars = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setKeepScreenOn" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                            result.success(null)
                        }
                    }

                    "getBrightness" -> {
                        val current = window.attributes.screenBrightness
                        if (current in 0.0f..1.0f) {
                            result.success(current.toDouble())
                        } else {
                            result.success(readSystemBrightnessNormalized())
                        }
                    }

                    "setBrightness" -> {
                        val value = (call.argument<Number>("value")?.toFloat() ?: 0.5f)
                            .coerceIn(0.01f, 1.0f)
                        runOnUiThread {
                            val lp = window.attributes
                            lp.screenBrightness = value
                            window.attributes = lp
                            result.success(null)
                        }
                    }

                    "resetBrightness" -> {
                        runOnUiThread {
                            val lp = window.attributes
                            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            window.attributes = lp
                            result.success(null)
                        }
                    }

                    "getSystemVolume" -> {
                        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                        if (audio == null) {
                            result.success(null)
                        } else {
                            val maxVol = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            val curVol = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
                            result.success(curVol.toDouble() / maxVol.toDouble())
                        }
                    }

                    "setSystemVolume" -> {
                        val value = (call.argument<Number>("value")?.toDouble() ?: 0.5)
                            .coerceIn(0.0, 1.0)
                        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                        if (audio == null) {
                            result.success(false)
                        } else {
                            val maxVol = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            val target = Math.round(value * maxVol).toInt().coerceIn(0, maxVol)
                            audio.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
                            result.success(true)
                        }
                    }

                    "setOrientation" -> {
                        val mode = call.argument<String>("mode") ?: "auto"
                        runOnUiThread {
                            requestedOrientation = when (mode) {
                                "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
                                "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                else -> ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
                            }
                            result.success(null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun readSystemBrightnessNormalized(): Double {
        return try {
            val raw = Settings.System.getInt(
                contentResolver,
                Settings.System.SCREEN_BRIGHTNESS,
            )
            var maxBrightness = 255
            val resId = resources.getIdentifier(
                "config_screenBrightnessSettingMaximum",
                "integer",
                "android",
            )
            if (resId != 0) {
                val sysMax = resources.getInteger(resId)
                if (sysMax > 0) {
                    maxBrightness = sysMax
                }
            }
            if (raw > maxBrightness) {
                maxBrightness = when {
                    raw <= 1023 -> 1023
                    raw <= 2047 -> 2047
                    raw <= 4095 -> 4095
                    else -> raw
                }
            }
            (raw.toDouble() / maxBrightness.toDouble()).coerceIn(0.01, 1.0)
        } catch (_: Throwable) {
            0.5
        }
    }
}
