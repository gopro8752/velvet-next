package tv.velvet.ui.home

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Precision
import androidx.compose.ui.platform.LocalContext
import tv.velvet.ui.components.longPressKeyGuard
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import kotlin.random.Random

/** A sparse field, drawn once per layout. No timer invalidates the whole TV screen. */
@Composable
internal fun NightSky(modifier: Modifier) {
    Box(modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithCache {
        val rand = Random(732)
        val stars = List(178) {
            Triple(Offset(rand.nextFloat() * size.width, rand.nextFloat() * size.height),
                (.24f + rand.nextFloat() * .55f).dp.toPx(), .13f + rand.nextFloat() * .61f)
        }
        val glow = Brush.radialGradient(
            listOf(Color(0x63443370), Color(0x2D483675), Color.Transparent),
            center = Offset(size.width * .59f, size.height * .49f), radius = size.height * .59f)
        onDrawBehind {
            drawRect(glow)
            stars.forEach { (center, radius, strength) ->
                drawCircle(Pearl, radius, center, alpha = strength * (center.x / size.width * 2).coerceAtMost(1f))
            }
        }
    })
}

private data class Position(val x: Float, val y: Float, val diameter: Float)

// Reserve the gap on the left for the path to Details. The three immediate
// neighbours sit directly above, below and to the right of the selection.
private val positions = mapOf(
    0 to Position(.454f, .493f, .434f),
    2 to Position(.85f, .449f, .264f),
    -1 to Position(.395f, .125f, .215f),
    1 to Position(.425f, .867f, .203f),
    -2 to Position(.159f, .25f, .182f),
    3 to Position(.746f, .782f, .248f),
    -3 to Position(.719f, .138f, .155f),
    4 to Position(.151f, .704f, .18f),
)

@Composable
internal fun Orrery(
    nodes: List<OrbitNode>,
    index: Int,
    mapOpen: Boolean,
    focus: FocusRequester,
    actionsFocus: FocusRequester,
    onSelect: (OrbitNode) -> Unit,
    onOpen: () -> Unit,
    onHold: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    val cards = remember(index, nodes) { orbitWindow(nodes, index) }
    // Count key repeats even if two events land within a single display frame.
    var cursor by remember(index, nodes) { mutableIntStateOf(index) }
    val scale = animateFloatAsState(if (mapOpen) .88f else 1f, tween(330), label = "mapDepth")
    // Keep a single native focus target. Re-centering or recycling an image never
    // moves focus behind the artwork or into the global navigation dock.
    BoxWithConstraints(
        modifier.focusRequester(focus).onFocusChanged { focused = it.isFocused }
            .longPressKeyGuard(onHold)
            .onPreviewKeyEvent { event ->
                val down = event.type == KeyEventType.KeyDown
                when (event.key) {
                    Key.DirectionLeft -> if (down) actionsFocus.requestFocus()
                    Key.DirectionRight, Key.DirectionDown, Key.DirectionUp -> if (down) {
                        val offset = when (event.key) {
                            Key.DirectionUp -> -1
                            Key.DirectionRight -> if (nodes.size > 2) 2 else 1
                            else -> 1
                        }
                        cursor = Math.floorMod(cursor + offset, nodes.size)
                        onSelect(nodes[cursor])
                    }
                    Key.Enter, Key.DirectionCenter, Key.NumPadEnter -> if (event.type == KeyEventType.KeyUp) onOpen()
                    else -> return@onPreviewKeyEvent false
                }
                true
            }.focusable()
    ) {
        val width = constraints.maxWidth.toFloat()
        val height = constraints.maxHeight.toFloat()
        val diameter = minOf(width, height) * positions.getValue(0).diameter
        val size = minOf(maxWidth, maxHeight) * positions.getValue(0).diameter
        OrbitLines()
        cards.forEach { (step, node) ->
            key(node.id, mapOpen) {
                val point = positions.getValue(step)
                val primary = step == 0
                val x = animateFloatAsState(point.x, tween(325), label = "orbitX")
                val y = animateFloatAsState(point.y, tween(325), label = "orbitY")
                val ratio = animateFloatAsState(point.diameter / positions.getValue(0).diameter,
                    tween(325), label = "lensSize")
                val click = { if (primary) onOpen() else onSelect(node) }
                val tap by rememberUpdatedState(click)
                val hold by rememberUpdatedState(onHold)
                Box(
                    Modifier.size(size).zIndex(if (primary) 2f else 1f)
                        .graphicsLayer {
                            translationX = width * x.value - diameter / 2
                            translationY = height * y.value - diameter / 2
                            val factor = if (primary) scale.value else 1f
                            scaleX = ratio.value * factor
                            scaleY = scaleX
                        }
                        .semantics { contentDescription = node.label; onClick { click(); true } }
                        .pointerInput(node.id) { detectTapGestures(onTap = { tap() }, onLongPress = { if (primary) hold() else tap() }) },
                ) {
                    ArtLens(node, primary, focused, mapOpen, point.diameter)
                }
            }
        }
    }
}

@Composable
private fun BoxScope.OrbitLines() {
    Canvas(Modifier.matchParentSize().graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }) {
        val pivot = Offset(size.width * .45f, size.height * .49f)
        fun orbit(width: Float, height: Float, tilt: Float, alpha: Float, fleck: Int) {
            val w = size.width * width
            val h = size.height * height
            val corner = Offset(pivot.x - w/2, pivot.y - h/2)
            rotate(tilt, pivot) {
                drawOval(Brush.linearGradient(
                    listOf(Iris.copy(.04f), Iris.copy(alpha), Pearl.copy(alpha * .65f), Iris.copy(.09f)),
                    start = corner, end = corner + Offset(w, h)),
                    topLeft = corner, size = Size(w, h), style = Stroke(.68.dp.toPx()))
                val angle = PI * fleck / 180.0
                val center = pivot + Offset(w/2 * cos(angle).toFloat(), h/2 * sin(angle).toFloat())
                drawCircle(Iris.copy(.2f), 3.5.dp.toPx(), center)
                drawCircle(Pearl.copy(.9f), 1.3.dp.toPx(), center)
            }
        }
        orbit(.87f, .647f, -24f, .38f, 162)
        orbit(.744f, .805f, 37f, .32f, 13)
        orbit(.74f, .63f, -42f, .22f, 267)
        orbit(.963f, .858f, -17f, .16f, 88)
    }
}

@Composable
private fun ArtLens(node: OrbitNode, primary: Boolean, focused: Boolean, mapOpen: Boolean, diameter: Float) {
    val lit = focused && primary
    // One glint once focus settles. No infinite transition, no per-frame paint allocation.
    val sweep = remember { Animatable(-1f) }
    LaunchedEffect(lit) {
        sweep.snapTo(-1f)
        if (lit) sweep.animateTo(1f, tween(860, delayMillis = 400))
    }
    // Satellites can cache the entire lens, including the refracted edge.
    // For the center cache only the art, leaving the sweep free to move.
    val cache = Modifier.graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
    Box(Modifier.fillMaxSize().then(if (primary) Modifier else cache).drawWithCache {
        val radius = size.minDimension / 2
        val shine = Brush.sweepGradient(listOf(
            Iris.copy(.72f), Pearl.copy(.2f), Iris.copy(.8f), Pearl, Iris.copy(.27f), Pearl, Iris.copy(.72f)))
        val glow = Brush.radialGradient(
            .0f to Color.Transparent, .70f to Color.Transparent,
            .79f to Color(0x809A7CFF), 1f to Color.Transparent,
            radius = radius * 1.24f
        )
        val specular = Brush.linearGradient(
            0f to Pearl.copy(.37f), .32f to Color.Transparent, .68f to Color.Transparent,
            1f to Iris.copy(.28f), start = Offset(radius, 0f), end = Offset(radius, size.height))
        val edge = Brush.radialGradient(
            .0f to Color.Transparent, .66f to Color.Transparent, .92f to Color(0x18251D4F),
            .97f to Color(0x459C89FF), 1f to Color(0x6DD7EBFF), radius = radius)
        val glint = Brush.linearGradient(
            0f to Color.Transparent, .36f to Color.Transparent, .45f to Color(0x19BBD8FF),
            .52f to Color(0x42FFFFFF), .55f to Color(0x22E8D8FF),
            .58f to Color.Transparent, .61f to Color(0x1AB8DCFF), .64f to Color.Transparent,
            1f to Color.Transparent,
            start = Offset(0f, radius * .64f), end = Offset(radius * 2f, radius * 1.36f))
        onDrawWithContent {
            if (lit) drawCircle(glow, radius * 1.24f)
            drawContent()
            drawCircle(edge)
            if (lit && sweep.value > -1f && sweep.value < 1f) {
                val displacement = radius * 1.65f * sweep.value
                translate(left = displacement) {
                    drawCircle(glint, radius, center - Offset(displacement, 0f))
                }
            }
            drawCircle(specular, radius, style = Stroke(6.dp.toPx()))
            drawCircle(shine, if (primary) radius else radius - 1.dp.toPx(), style = Stroke((if (primary) 1.45.dp else 2.dp).toPx()))
            if (lit) {
                drawCircle(Pearl.copy(.95f), radius + 4.5.dp.toPx(), style = Stroke(1.8.dp.toPx()))
                drawArc(Pearl.copy(.84f), 211f, 53f, false, style = Stroke(2.3.dp.toPx(), cap = StrokeCap.Round))
                drawCircle(Iris.copy(.30f), radius + 8.dp.toPx(), style = Stroke(.65.dp.toPx()))
            }
            node.progress?.takeIf { it > 0 && primary }?.let { progress ->
                drawArc(Iris, -90f, 360f * progress, false, style = Stroke(3.2.dp.toPx(), cap = StrokeCap.Round))
            }
        }
    }) {
        // Rasterize each mask at one size, then change only the layer transform
        // during navigation. The glint and glow remain outside the reusable layer.
        Box(Modifier.fillMaxSize().then(if (primary) cache else Modifier)
            .clip(CircleShape).background(Color(0xFF2B2942)), contentAlignment = Alignment.Center) {
            val portrait = !mapOpen && node.card?.queued?.episode == null && node.portrait != node.art
            val context = LocalContext.current
            val art = if (portrait) node.portrait else node.art
            val request = remember(context, art) {
                ImageRequest.Builder(context).data(art).size(420, 420)
                    .precision(Precision.INEXACT).crossfade(false).build()
            }
            AsyncImage(model = request,
                alignment = if (portrait) BiasAlignment(0f, -.07f) else Alignment.Center,
                contentDescription = null, contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize())
            val shade = remember(mapOpen) {
                Brush.verticalGradient(0f to Pearl.copy(.09f), .22f to Color.Transparent,
                    .54f to Ink.copy(if (mapOpen) .44f else .02f),
                    1f to Ink.copy(if (mapOpen) .87f else .32f))
            }
            Box(Modifier.fillMaxSize().background(shade))
            if (mapOpen || node.art == null) {
                val font = if (primary) 23.sp else if (diameter < .19f) 24.sp else 21.sp
                Text(node.label, style = MaterialTheme.typography.titleLarge.copy(
                    fontSize = font, lineHeight = font * 1.08f, fontWeight = FontWeight.SemiBold,
                    shadow = androidx.compose.ui.graphics.Shadow(Ink, Offset(0f, 2f), 7f)),
                    textAlign = TextAlign.Center, maxLines = 3, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.fillMaxWidth(.82f), color = Pearl)
            }
        }
    }
}
