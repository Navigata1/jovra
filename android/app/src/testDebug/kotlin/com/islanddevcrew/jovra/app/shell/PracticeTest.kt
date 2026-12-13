package com.islanddevcrew.jovra.app.shell

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.performClick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PracticeTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun sessionsOffersExplicitPreviewWithoutOpeningMedia() {
        destination("Sessions").performClick()
        compose.onNode(hasText("Preview video") and hasClickAction()).assertIsDisplayed()
        compose.onNode(hasText("Play") and hasClickAction()).assertDoesNotExist()
    }

    @Test
    fun practiceSurvivesNavigationAndUndoAndFinish() {
        destination("Record").performClick()
        fun tap(label: String) {
            val ready = hasText(label) and hasClickAction() and isEnabled()
            compose.waitUntil(5000) { compose.onAllNodes(ready).fetchSemanticsNodes().size == 1 }
            compose.onNode(ready).performClick()
        }
        tap("In")
        tap("Fault")
        compose.waitUntil(5000) { compose.onAllNodes(hasText("1 of 2 in · 50% · Manual")).fetchSemanticsNodes().size == 1 }
        tap("In")
        compose.waitUntil(5000) { compose.onAllNodes(hasText("2 of 3 in · 67% · Manual")).fetchSemanticsNodes().size == 1 }
        tap("Undo")
        compose.waitUntil(5000) { compose.onAllNodes(hasText("1 of 2 in · 50% · Manual")).fetchSemanticsNodes().size == 1 }
        compose.activityRule.scenario.recreate()
        destination("Record").assertIsSelected()
        destination("Insights").performClick()
        compose.onNode(hasText("1 of 2 in · 50% · Manual")).assertIsDisplayed()
        destination("Record").performClick()
        tap("Undo")
        tap("Finish practice")
        compose.waitUntil(5000) { compose.onAllNodes(hasText("Practice history")).fetchSemanticsNodes().size == 1 }
        destination("Sessions").assertIsSelected()
        compose.onNode(hasText("1 of 1 in · 100% · Manual")).assertIsDisplayed()
    }

    private fun destination(name: String) = compose.onNode(hasText(name) and hasClickAction())
}
