package com.islanddevcrew.jovra.app.shell

import android.content.Context
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.islanddevcrew.jovra.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// Each serve is an event. A separator closes the current drill, including across restarts.
internal data class ServeLog(val events: String = "") {
    val active get() = events.substringAfterLast('|')
    val completed get() = events.split('|').dropLast(1)
    fun serve(inside: Boolean) = ServeLog(events + if (inside) "I" else "F")
    fun undo() = if (active.isEmpty()) this else ServeLog(events.dropLast(1))
    fun finish() = if (active.isEmpty()) this else ServeLog("$events|")
}

@Composable
private fun Summary(events: String) {
    val inside = events.count { it == 'I' }
    val total = inside + events.count { it == 'F' }
    Text(
        if (total == 0) stringResource(R.string.practice_empty)
        else stringResource(R.string.practice_summary, inside, total, (inside * 100L / total).toInt()),
        style = MaterialTheme.typography.titleLarge,
        color = MaterialTheme.colorScheme.primary,
    )
}

@Composable
internal fun Practice(tab: ShellDestination, navigate: (ShellDestination) -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("practice-v1", Context.MODE_PRIVATE) }
    var log by remember { mutableStateOf(ServeLog(prefs.getString("serves", "").orEmpty())) }
    var hand by remember { mutableStateOf(prefs.getString("hand", null)) }
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf(false) }
    fun save(next: ServeLog, after: () -> Unit = {}) {
        if (busy) return
        busy = true
        scope.launch {
            error = !withContext(Dispatchers.IO) { prefs.edit().putString("serves", next.events).commit() }
            busy = false
            if (!error) {
                log = next
                after()
            }
        }
    }
    val wide = Modifier.fillMaxWidth()
    val active = log.active.isNotEmpty()
    Text(stringResource(when (tab) {
        ShellDestination.Home -> R.string.practice_home
        ShellDestination.Record -> R.string.practice_log
        ShellDestination.Sessions -> R.string.practice_history
        ShellDestination.Insights -> R.string.practice_accuracy
        ShellDestination.Profile -> R.string.practice_profile
    }), style = MaterialTheme.typography.titleMedium)
    if (error) Text(stringResource(R.string.practice_error), color = MaterialTheme.colorScheme.error)
    when (tab) {
        ShellDestination.Home -> {
            Summary(log.active)
            Text(stringResource(R.string.practice_manual))
            Button({ navigate(ShellDestination.Record) }, wide) {
                Text(stringResource(if (active) R.string.practice_resume else R.string.practice_start))
            }
        }
        ShellDestination.Record -> {
            Summary(log.active)
            Button({ save(log.serve(true)) }, wide, enabled = !busy) { Text(stringResource(R.string.practice_in)) }
            OutlinedButton({ save(log.serve(false)) }, wide, enabled = !busy) { Text(stringResource(R.string.practice_fault)) }
            TextButton({ save(log.undo()) }, wide, enabled = active && !busy) { Text(stringResource(R.string.practice_undo)) }
            FilledTonalButton({ save(log.finish()) { navigate(ShellDestination.Sessions) } }, wide, enabled = active && !busy) {
                Text(stringResource(R.string.practice_finish))
            }
        }
        ShellDestination.Sessions -> {
            val sessions = log.completed
            if (sessions.isEmpty()) Text(stringResource(R.string.practice_none))
            for (index in sessions.indices.reversed()) {
                HorizontalDivider()
                Text(stringResource(R.string.practice_number, index + 1))
                Summary(sessions[index])
            }
        }
        ShellDestination.Insights -> {
            Text(stringResource(R.string.practice_all))
            Summary(log.events)
        }
        ShellDestination.Profile -> {
            Text(stringResource(R.string.practice_local))
            for ((value, label) in listOf("L" to R.string.practice_left, "R" to R.string.practice_right)) {
                FilterChip(hand == value, {
                    hand = if (hand == value) null else value
                    prefs.edit().putString("hand", hand).apply()
                }, { Text(stringResource(label)) })
            }
        }
    }
}
