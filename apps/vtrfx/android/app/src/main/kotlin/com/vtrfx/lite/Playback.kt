package com.vtrfx.lite

import android.app.Activity
import android.graphics.Color
import android.os.Bundle
import android.view.Gravity
import android.net.Uri
import java.io.File
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.MediaController
import android.widget.VideoView

/** A private activity keeps playback local even when no player is installed. */
class Playback : Activity() {
    private lateinit var player: VideoView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val file = intent.getStringExtra("path") ?: return finish()
        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)
        player = VideoView(this)
        root.addView(player, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        val button = ImageButton(this).apply {
            contentDescription = getString(R.string.close_player)
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setBackgroundColor(0x70000000)
        }
        val size = (resources.displayMetrics.density * 52).toInt()
        root.addView(button, FrameLayout.LayoutParams(size, size, Gravity.START or Gravity.TOP))
        root.setOnApplyWindowInsetsListener { _, insets ->
            @Suppress("DEPRECATION")
            root.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            insets
        }
        button.setOnClickListener { finish() }
        setContentView(root)
        setResult(RESULT_OK)
        player.setMediaController(MediaController(this).apply { setAnchorView(player) })
        player.setOnErrorListener { _, _, _ -> setResult(RESULT_CANCELED); finish(); true }
        player.setVideoURI(Uri.fromFile(File(file)))
        player.start()
    }

    override fun onPause() {
        if (::player.isInitialized && player.isPlaying) player.pause()
        super.onPause()
    }

    override fun onDestroy() {
        if (::player.isInitialized) player.stopPlayback()
        super.onDestroy()
    }
}
