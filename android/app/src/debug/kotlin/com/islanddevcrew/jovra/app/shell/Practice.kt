package com.islanddevcrew.jovra.app.shell

import android.content.Context
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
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
        else stringResource(R.string.practice_summary, inside, total, ((inside * 100L + total / 2) / total).toInt()),
        style = MaterialTheme.typography.titleLarge,
        color = MaterialTheme.colorScheme.primary,
    )
}

// A rotation must not cancel a queued write or reload an older drill over it.
internal class PracticeModel(app: Application) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("practice-v1", Context.MODE_PRIVATE)
    var log by mutableStateOf(ServeLog(prefs.getString("serves", "").orEmpty()))
        private set
    var hand by mutableStateOf(prefs.getString("hand", null))
        private set
    var busy by mutableStateOf(false)
        private set
    var error by mutableStateOf(false)
        private set
    var finished by mutableStateOf(false)

    fun select(value: String) {
        hand = if (hand == value) null else value
        prefs.edit().putString("hand", hand).apply()
    }

    fun save(next: ServeLog, finish: Boolean = false) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            error = !withContext(Dispatchers.IO) { prefs.edit().putString("serves", next.events).commit() }
            busy = false
            if (!error) {
                log = next
                finished = finish
            }
        }
    }
}

@Composable
internal fun Practice(tab: ShellDestination, navigate: (ShellDestination) -> Unit) {
    val model = viewModel<PracticeModel>()
    val log = model.log
    val busy = model.busy
    LaunchedEffect(model.finished) {
        if (model.finished) {
            model.finished = false
            if (tab == ShellDestination.Record) navigate(ShellDestination.Sessions)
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
    if (model.error) Text(stringResource(R.string.practice_error), color = MaterialTheme.colorScheme.error)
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
            Button({ model.save(log.serve(true)) }, wide, enabled = !busy) { Text(stringResource(R.string.practice_in)) }
            OutlinedButton({ model.save(log.serve(false)) }, wide, enabled = !busy) { Text(stringResource(R.string.practice_fault)) }
            TextButton({ model.save(log.undo()) }, wide, enabled = active && !busy) { Text(stringResource(R.string.practice_undo)) }
            FilledTonalButton({ model.save(log.finish(), finish = true) }, wide, enabled = active && !busy) {
                Text(stringResource(R.string.practice_finish))
            }
        }
        ShellDestination.Sessions -> {
            VideoPreview()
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
                FilterChip(model.hand == value, { model.select(value) }, { Text(stringResource(label)) })
            }
        }
    }
}
