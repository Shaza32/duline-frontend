
package com.example.planning_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

import at.nestly.app.R
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode

// Shared native splash design.
private object DulineSplash {

    fun create(context: Context): FrameLayout {

        fun dp(value: Int): Int {
            return (
                value * context.resources.displayMetrics.density + 0.5f
            ).toInt()
        }

        val splash = FrameLayout(context).apply {
            setBackgroundColor(Color.parseColor("#101010"))
            isClickable = true
            isFocusable = true
        }

        // Original background.
        val background = ImageView(context).apply {
            setImageResource(R.drawable.duline_background)
            scaleType = ImageView.ScaleType.CENTER_CROP
        }

        splash.addView(
            background,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )

        // Centered branding.
        val branding = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
        }

        val logo = ImageView(context).apply {
            setImageResource(R.drawable.duline_logo_new)
            scaleType = ImageView.ScaleType.FIT_CENTER
        }

        branding.addView(
            logo,
            LinearLayout.LayoutParams(dp(300), dp(200))
        )

        // Original DULINE title.
        val title = TextView(context).apply {
            text = "DULINE"
            textSize = 36f
            gravity = Gravity.CENTER
            letterSpacing = 8f / 36f
            includeFontPadding = false
            setTextColor(Color.WHITE)

            typeface = if (Build.VERSION.SDK_INT >= 28) {
                Typeface.create(Typeface.DEFAULT, 600, false)
            } else {
                Typeface.create(
                    "sans-serif-medium",
                    Typeface.NORMAL
                )
            }
        }

        title.addOnLayoutChangeListener {
            _, _, _, _, _, _, _, _, _ ->

            title.paint.shader = LinearGradient(
                0f,
                0f,
                0f,
                title.height.toFloat().coerceAtLeast(1f),
                intArrayOf(
                    Color.parseColor("#FFE8A3"),
                    Color.parseColor("#FFD36A"),
                    Color.parseColor("#E9AA35"),
                    Color.parseColor("#B97819")
                ),
                floatArrayOf(0f, 0.35f, 0.70f, 1f),
                Shader.TileMode.CLAMP
            )

            title.invalidate()
        }

        branding.addView(
            title,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = dp(4)
            }
        )

        splash.addView(
            branding,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER
            )
        )

        // Original company branding.
        val footer = TextView(context).apply {
            text = "by HASKI"
            textSize = 12f
            letterSpacing = 3f / 12f
            gravity = Gravity.CENTER
            includeFontPadding = false
            setTextColor(Color.parseColor("#A0A0A0"))
        }

        splash.addView(
            footer,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            ).apply {
                bottomMargin = dp(50)
            }
        )

        return splash
    }
}

// Lightweight native launcher.
class SplashActivity : Activity() {

    private var launched = false

    override fun onCreate(savedInstanceState: Bundle?) {
        setTheme(R.style.NormalTheme)
        super.onCreate(savedInstanceState)

        val splash = DulineSplash.create(this)
        setContentView(splash)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            splashScreen.setOnExitAnimationListener {
                it.remove()
            }
        }

        // Allow the native splash to render before starting Flutter.
        splash.postOnAnimation {
            splash.postOnAnimation {
                if (!launched && !isFinishing && !isDestroyed) {
                    launched = true

                    startActivity(
                        Intent(this, MainActivity::class.java)
                    )

                    overridePendingTransition(0, 0)
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()

        if (launched) {
            finish()
            overridePendingTransition(0, 0)
        }
    }
}

// Flutter host activity.
class MainActivity : FlutterActivity() {

    private var nativeSplash: FrameLayout? = null
    private var flutterReady = false

    override fun getRenderMode(): RenderMode {
        return RenderMode.texture
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Keep the same branding visible while Flutter initializes.
        if (!flutterReady) {
            val splash = DulineSplash.create(this)

            nativeSplash = splash

            addContentView(
                splash,
                ViewGroup.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.MATCH_PARENT
                )
            )
        }
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()

        // Remove the native overlay after the first Flutter frame.
        flutterReady = true

        nativeSplash?.let { splash ->
            (splash.parent as? ViewGroup)?.removeView(splash)
        }

        nativeSplash = null
    }
}
