package tv.velvet.ui.home

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.DeleteOutline
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.tv.material3.*

/** Up from a category lands on Play all. Down returns to its last selected episode. */
@Composable
internal fun CategoryControls(
    playAll: FocusRequester,
    cards: FocusRequester,
    hero: FocusRequester?,
    onPlayAll: (Boolean) -> Unit,
    onDelete: () -> Unit,
) {
    val nav = Modifier.height(29.dp).focusProperties {
        down = cards
        if (hero != null) up = hero
    }
    val colors = ClickableSurfaceDefaults.colors(
        containerColor = Pearl.copy(.12f), contentColor = Pearl,
        focusedContainerColor = Iris, focusedContentColor = Ink,
    )
    Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        listOf(false, true).forEach { shuffle ->
            Surface(
                onClick = { onPlayAll(shuffle) }, colors = colors,
                shape = ClickableSurfaceDefaults.shape(androidx.compose.foundation.shape.CircleShape),
                modifier = if (shuffle) nav else nav.focusRequester(playAll),
            ) {
                Row(Modifier.padding(horizontal = 12.dp), verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Icon(if (shuffle) Icons.Filled.Shuffle else Icons.Filled.PlayArrow, null, Modifier.size(15.dp))
                    Text(if (shuffle) "Shuffle" else "Play all", style = MaterialTheme.typography.labelMedium)
                }
            }
        }
        Surface(
            onClick = onDelete, modifier = nav.size(29.dp), colors = colors,
            shape = ClickableSurfaceDefaults.shape(androidx.compose.foundation.shape.CircleShape),
        ) {
            Icon(Icons.Filled.DeleteOutline, "Delete category", Modifier.padding(6.dp))
        }
    }
}
