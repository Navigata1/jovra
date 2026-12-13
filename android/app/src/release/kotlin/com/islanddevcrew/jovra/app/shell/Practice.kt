package com.islanddevcrew.jovra.app.shell

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.islanddevcrew.jovra.app.R

@Suppress("UNUSED_PARAMETER")
@Composable
internal fun Practice(tab: ShellDestination, navigate: (ShellDestination) -> Unit) {
    Text(stringResource(R.string.shell_placeholder))
}
