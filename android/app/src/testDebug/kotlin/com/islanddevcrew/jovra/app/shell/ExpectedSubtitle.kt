package com.islanddevcrew.jovra.app.shell

internal fun expectedSubtitle(selected: String): String = mapOf("Home" to "Serve practice", "Record" to "Log a serve", "Insights" to "Serve accuracy", "Profile" to "Practice settings", "Sessions" to "Practice history").getValue(selected)
