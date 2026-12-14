package tv.velvet.ui.home

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.GridView
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.*
import tv.velvet.data.local.ProfileEntity
import tv.velvet.ui.profile.ProfileAvatar

@Composable
internal fun HomeTopBar(
    lens: HomeLens,
    onLens: (HomeLens) -> Unit,
    mapOpen: Boolean,
    onCollections: () -> Unit,
    onCreate: () -> Unit,
    profile: ProfileEntity?,
    onProfile: () -> Unit,
    lensFocus: Map<HomeLens, FocusRequester>,
    collectionsFocus: FocusRequester,
    createFocus: FocusRequester,
    playFocus: FocusRequester?,
) {
    val nav = Modifier.focusProperties { if (playFocus != null) down = playFocus }
    Row(
        modifier = Modifier.fillMaxWidth().padding(start = 48.dp, end = 48.dp, top = 22.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("VELVET", style = MaterialTheme.typography.titleLarge.copy(letterSpacing = 5.sp), color = Pearl)
        Spacer(Modifier.width(28.dp))
        Row(Modifier.background(Ink.copy(.49f), CircleShape).border(.8.dp, Pearl.copy(.18f), CircleShape)
            .padding(3.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            HomeLens.entries.forEach { choice ->
                HeaderButton(nav.focusRequester(lensFocus.getValue(choice)), selected = choice == lens,
                    onClick = { onLens(choice) }) {
                    Text(choice.label, style = MaterialTheme.typography.labelMedium,
                        modifier = Modifier.padding(horizontal = 14.dp))
                }
            }
        }
        Spacer(Modifier.weight(1f))
        HeaderButton(nav.focusRequester(collectionsFocus), prominent = true, onClick = onCollections) {
            Row(Modifier.padding(horizontal = 13.dp), horizontalArrangement = Arrangement.spacedBy(7.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.GridView, null, Modifier.size(15.dp))
                Text(if (mapOpen) "Back to titles" else "Collections", style = MaterialTheme.typography.labelMedium)
            }
        }
        Spacer(Modifier.width(12.dp))
        HeaderButton(nav.focusRequester(createFocus).width(34.dp), prominent = true, onClick = onCreate) {
            Icon(Icons.Filled.Add, "Create category", Modifier.size(19.dp))
        }
        if (profile != null) {
            Spacer(Modifier.width(13.dp))
            HeaderButton(nav.width(34.dp), onClick = onProfile) { ProfileAvatar(profile, size = 30.dp) }
        }
    }
}

@Composable
private fun HeaderButton(
    modifier: Modifier,
    selected: Boolean = false,
    prominent: Boolean = false,
    onClick: () -> Unit,
    content: @Composable () -> Unit,
) {
    Surface(
        onClick = onClick, modifier = modifier.height(if (prominent) 34.dp else 30.dp),
        shape = ClickableSurfaceDefaults.shape(CircleShape),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = when {
                selected -> Iris.copy(.24f)
                prominent -> Ink.copy(.60f)
                else -> Color.Transparent
            },
            contentColor = if (selected) Iris else Pearl,
            focusedContainerColor = Pearl, focusedContentColor = Ink,
            pressedContainerColor = Iris, pressedContentColor = Ink,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.04f),
        border = ClickableSurfaceDefaults.border(
            border = if (prominent) Border(BorderStroke(.8.dp, Pearl.copy(.20f)), shape = CircleShape)
                else Border.None,
            focusedBorder = Border(BorderStroke(1.5.dp, Iris), inset = 2.dp, shape = CircleShape),
        ),
    ) { Box(Modifier.fillMaxHeight(), contentAlignment = Alignment.Center) { content() } }
}
