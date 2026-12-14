package tv.velvet.ui.home

import android.graphics.drawable.Drawable
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.outlined.Info
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.*
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.delay
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import java.util.Locale

internal val Ink = Color(0xFF090913)
internal val Pearl = Color(0xFFFAF8FF)
internal val Iris = Color(0xFFD3C4FF)
internal val Haze = Color(0xFFDFDDEA)

/** Keep the previous frame visible while fetching. One drawable fade, no stacked full-screen layers. */
@Composable
internal fun HeroBackdrop(url: String?) {
    var settled by remember { mutableStateOf(url) }
    LaunchedEffect(url) {
        if (settled != null && url != null) delay(115)
        settled = url
    }
    val context = LocalContext.current
    val previous = remember { mutableStateOf<Drawable?>(null) }
    if (settled != null) {
        val request = remember(context, settled) {
            ImageRequest.Builder(context).data(settled).placeholder(previous.value)
                .size(1280, 720).crossfade(160).build()
        }
        AsyncImage(
            model = request, contentDescription = null, contentScale = ContentScale.Crop,
            onSuccess = { previous.value = it.result.drawable },
            modifier = Modifier.fillMaxSize(),
        )
    }
    val horizontal = remember {
        Brush.horizontalGradient(
            0f to Ink.copy(.70f), .32f to Ink.copy(.39f), .50f to Ink.copy(.68f), .67f to Ink.copy(.97f), 1f to Ink
        )
    }
    val vertical = remember {
        Brush.verticalGradient(
            0f to Ink.copy(.66f), .22f to Ink.copy(.09f), .43f to Ink.copy(.25f),
            .57f to Ink.copy(.69f), .84f to Ink.copy(.92f), 1f to Ink
        )
    }
    // Keep both scrims in one reusable texture while the art crossfades.
    Box(Modifier.fillMaxSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .background(horizontal).background(vertical))
}

@Composable
internal fun HeroBillboard(
    item: MediaItem,
    card: HomeCard,
    inMyList: Boolean,
    group: HomeCollection,
    detailsFocus: FocusRequester,
    orbitFocus: FocusRequester,
    collectionsFocus: FocusRequester,
    onRelated: (() -> Unit)?,
    onOptions: () -> Unit,
    onQueue: (Boolean) -> Unit,
    onDelete: () -> Unit,
    onPlay: () -> Unit,
    onDetails: () -> Unit,
    onToggleMyList: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val contextual = remember { FocusRequester() }
    Column(modifier.padding(start = 48.dp, end = 12.dp), verticalArrangement = Arrangement.Center) {
        Text(group.title, color = Iris, style = MaterialTheme.typography.labelLarge,
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(14.dp))
        Box(Modifier.height(95.dp).fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
            var ready by remember(item.logoUrl) { mutableStateOf(false) }
            if (!ready) Text(item.title, color = Pearl, style = MaterialTheme.typography.displayMedium,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (item.logoUrl != null) AsyncImage(
                model = item.logoUrl, contentDescription = item.title,
                contentScale = ContentScale.Fit, alignment = Alignment.CenterStart,
                onSuccess = { ready = true }, onError = { ready = false },
                modifier = Modifier.fillMaxWidth(.92f).fillMaxHeight(),
            )
        }
        Spacer(Modifier.height(10.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            item.rating?.takeIf { it > 0 }?.let {
                Text("★ " + String.format(Locale.US, "%.1f", it), color = Iris, style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.width(13.dp))
            }
            Text(buildList {
                item.year?.takeIf(String::isNotBlank)?.let { add(it) }
                add(if (item.type == MediaType.SHOW) "Series" else "Movie")
                item.runtimeMinutes?.takeIf { it > 0 }?.let { add(formatRuntime(it)) }
                addAll(item.genres.take(2))
            }.joinToString("   ·   "), color = Pearl, style = MaterialTheme.typography.labelMedium,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.height(7.dp))
        val description = card.subtitle?.let { subtitle ->
            if (card.queued != null) subtitle else listOfNotNull(subtitle, item.overview).joinToString("   ·   ")
        } ?: item.overview.orEmpty()
        Text(description, color = Haze, style = MaterialTheme.typography.bodyMedium.copy(lineHeight = 18.sp),
            maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.height(37.dp))
        Spacer(Modifier.height(14.dp))
        val escape = Modifier.focusProperties { up = collectionsFocus; down = contextual }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Button(onClick = onPlay, modifier = escape,
                colors = ButtonDefaults.colors(
                    containerColor = Pearl.copy(.88f), contentColor = Ink,
                    focusedContainerColor = Pearl, focusedContentColor = Ink,
                    pressedContainerColor = Iris, pressedContentColor = Ink,
                ),
                border = ButtonDefaults.border(focusedBorder = Border(BorderStroke(1.5.dp, Iris),
                    inset = 3.dp, shape = CircleShape)),
            ) {
                Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(19.dp))
                Spacer(Modifier.width(5.dp))
                Text(if (card.resume != null) "Resume" else "Play")
            }
            val secondary = ButtonDefaults.colors(
                containerColor = Pearl.copy(.13f), contentColor = Pearl,
                focusedContainerColor = Iris, focusedContentColor = Ink,
                pressedContainerColor = Haze, pressedContentColor = Ink,
            )
            Button(onClick = onDetails, modifier = escape.focusRequester(detailsFocus), colors = secondary) {
                Icon(Icons.Outlined.Info, null, Modifier.size(17.dp))
                Spacer(Modifier.width(6.dp))
                Text("Details")
            }
            Button(onClick = onToggleMyList, modifier = escape.focusProperties { right = orbitFocus }, colors = secondary) {
                Icon(if (inMyList) Icons.Filled.Check else Icons.Filled.Add, if (inMyList) "Remove from My List" else "Add to My List", Modifier.size(17.dp))
            }
        }
        Spacer(Modifier.height(17.dp))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (group.category != null) CategoryControls(contextual, orbitFocus, detailsFocus, onQueue, onDelete)
            else Surface(
                onClick = onRelated ?: onOptions,
                modifier = Modifier.height(32.dp).focusRequester(contextual)
                    .focusProperties {
                        up = detailsFocus
                        right = orbitFocus
                    },
                shape = ClickableSurfaceDefaults.shape(CircleShape),
                colors = ClickableSurfaceDefaults.colors(containerColor = Color.Transparent, contentColor = Iris,
                    focusedContainerColor = Iris, focusedContentColor = Ink),
            ) {
                Row(Modifier.fillMaxHeight().padding(horizontal = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (onRelated != null) Icons.Filled.AutoAwesome else Icons.Filled.MoreHoriz, null, Modifier.size(15.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(if (onRelated != null) "More like this" else "More options", style = MaterialTheme.typography.labelMedium)
                }
            }
        }
    }
}

@Composable
internal fun CollectionBillboard(
    group: HomeCollection,
    primary: FocusRequester,
    orbit: FocusRequester,
    lens: FocusRequester,
    onOpen: () -> Unit,
    onQueue: (Boolean) -> Unit,
    onDelete: () -> Unit,
    modifier: Modifier,
) {
    val playAll = remember { FocusRequester() }
    Column(modifier.padding(start = 48.dp, end = 10.dp), verticalArrangement = Arrangement.Center) {
        Text("Collections", style = MaterialTheme.typography.labelLarge, color = Iris)
        Spacer(Modifier.height(16.dp))
        Text(group.title, style = MaterialTheme.typography.displayMedium, color = Pearl,
            maxLines = 3, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(10.dp))
        Text(if (group.cards.size == 1) "1 title" else "${group.cards.size} titles",
            style = MaterialTheme.typography.labelLarge, color = Iris)
        Spacer(Modifier.height(8.dp))
        Text(group.cards.take(4).joinToString("   ·   ") { it.queued?.episodeTitle ?: it.item.title },
            color = Haze, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(20.dp))
        Button(onClick = onOpen, modifier = Modifier.focusRequester(primary).focusProperties {
            right = orbit
            up = lens
            if (group.category != null) down = playAll
        }, colors = ButtonDefaults.colors(containerColor = Pearl.copy(.14f), contentColor = Pearl,
            focusedContainerColor = Pearl, focusedContentColor = Ink)) {
            Text("Explore collection")
        }
        if (group.category != null) {
            Spacer(Modifier.height(14.dp))
            CategoryControls(playAll, orbit, primary, onQueue, onDelete)
        }
    }
}

private fun formatRuntime(minutes: Int): String {
    val h = minutes / 60
    val m = minutes % 60
    return when {
        h > 0 && m > 0 -> "${h}h ${m}m"
        h > 0 -> "${h}h"
        else -> "${m}m"
    }
}
