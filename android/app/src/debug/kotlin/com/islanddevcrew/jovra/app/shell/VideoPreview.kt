package com.islanddevcrew.jovra.app.shell

import android.content.ActivityNotFoundException
import android.net.Uri
import android.widget.VideoView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.Button
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.Lifecycle
import com.islanddevcrew.jovra.app.R

/** Temporary read-only access. No persisted permission, network URL or session record. */
@Composable
internal fun VideoPreview() {
    var movie by remember { mutableStateOf<Uri?>(null) }
    var failed by remember { mutableStateOf(false) }
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            failed = uri.scheme != "content" || uri.authority.isNullOrEmpty()
            if (!failed) movie = uri
        }
    }
    val source = movie
    if (failed) Text(stringResource(R.string.video_error))
    if (source == null) {
        OutlinedButton(onClick = {
            failed = false
            try {
                choose.launch(arrayOf("video/*"))
            } catch (_: ActivityNotFoundException) {
                failed = true
            }
        }) { Text(stringResource(R.string.video_preview)) }
        return
    }
    var player by remember { mutableStateOf<VideoView?>(null) }
    var playing by remember { mutableStateOf(false) }
    var ready by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) {
        player?.pause()
        playing = false
    }
    Text(stringResource(R.string.video_temporary))
    AndroidView(
        modifier = Modifier.fillMaxWidth().height(180.dp),
        factory = { context ->
            VideoView(context).apply {
                player = this
                setOnPreparedListener {
                    ready = true
                    seekTo(1)
                }
                setOnCompletionListener {
                    playing = false
                    seekTo(1)
                }
                setOnErrorListener { _, _, _ ->
                    failed = true
                    movie = null
                    true
                }
                setVideoURI(source)
            }
        },
        onRelease = { it.stopPlayback() },
    )
    Button(onClick = {
        if (playing) player?.pause() else player?.start()
        playing = !playing
    }, enabled = ready) {
        Text(stringResource(if (playing) R.string.video_pause else R.string.video_play))
    }
    OutlinedButton(onClick = { movie = null }) { Text(stringResource(R.string.video_close)) }
}
