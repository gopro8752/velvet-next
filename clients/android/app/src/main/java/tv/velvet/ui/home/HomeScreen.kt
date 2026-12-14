package tv.velvet.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Row
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.filled.Replay
import androidx.compose.material.icons.outlined.Info
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.type
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import androidx.tv.material3.Button
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import tv.velvet.VelvetApp
import tv.velvet.data.categories.Category
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaDetails
import tv.velvet.data.model.MediaType
import tv.velvet.data.model.PlayTarget
import tv.velvet.ui.components.MediaAction
import tv.velvet.ui.components.MediaActionsSheet
import tv.velvet.ui.components.velvetButtonColors
import tv.velvet.ui.theme.VelvetColors

/** The title sky and the collection map share a stable D-pad target. */
@Composable
fun HomeScreen(
    onItemClick: (MediaItem) -> Unit,
    onPlay: (PlayTarget) -> Unit,
    onProfile: () -> Unit,
    launcherRequest: tv.velvet.data.launcher.LauncherRequest? = null,
    onLauncherRequestHandled: () -> Unit = {},
) {
    val app = LocalContext.current.applicationContext as VelvetApp
    val vm: HomeViewModel = viewModel(
        factory = viewModelFactory { initializer { HomeViewModel(app.container) } }
    )

    val categoryProfileId by vm.categoryProfileId.collectAsStateWithLifecycle()
    val generatedCategories by vm.generatedCategories.collectAsStateWithLifecycle()
    val queuePreparing by vm.queuePreparing.collectAsStateWithLifecycle()
    val queueError by vm.queueError.collectAsStateWithLifecycle()
    val categoryBusy by vm.categoryBusy.collectAsStateWithLifecycle()
    val categoryError by vm.categoryError.collectAsStateWithLifecycle()
    var categoryDialog by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(launcherRequest?.id) {
        val request = launcherRequest ?: return@LaunchedEffect
        when (request.destination) {
            "create" -> categoryDialog = true
            "category" -> request.categoryId?.let { vm.playCategoryById(it, request.shuffle, onPlay) }
        }
        onLauncherRequestHandled()
    }
    var categoryActions by remember(categoryProfileId) { mutableStateOf<Pair<Category, CategoryItem>?>(null) }
    var categoryToDelete by remember(categoryProfileId) { mutableStateOf<Category?>(null) }
    var categoryDeleting by remember(categoryProfileId) { mutableStateOf(false) }
    var categoryDeleteError by remember(categoryProfileId) { mutableStateOf<String?>(null) }
    var restoreCreateFocus by remember(categoryProfileId) { mutableStateOf(false) }
    val createCategoryFocus = remember { FocusRequester() }
    LaunchedEffect(restoreCreateFocus, categoryToDelete) {
        if (restoreCreateFocus && categoryToDelete == null) {
            withFrameNanos { }
            createCategoryFocus.requestFocus()
            restoreCreateFocus = false
        }
    }
    val hero by vm.hero.collectAsStateWithLifecycle()
    val seed by vm.recommendationSeed.collectAsStateWithLifecycle()
    val continueWatching by vm.continueWatching.collectAsStateWithLifecycle()
    val myList by vm.myList.collectAsStateWithLifecycle()
    val tmdbRows by vm.tmdbRows.collectAsStateWithLifecycle()
    val rowStates by vm.rowStates.collectAsStateWithLifecycle()
    val homeUnavailable by vm.homeUnavailable.collectAsStateWithLifecycle()
    val actionsFor by vm.actionsFor.collectAsStateWithLifecycle()
    val activeProfile by vm.activeProfile.collectAsStateWithLifecycle()

    // Cross-device resume: pull watch state the moment Home becomes visible (he may have
    // walked up to a TV that never left this screen), and keep the pull cadence tight
    // while it stays visible. Leaving Home hands the cadence back to the 60s default.
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> vm.onHomeResumed()
                Lifecycle.Event.ON_PAUSE -> vm.onHomePaused()
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            lifecycleOwner.lifecycle.removeObserver(observer)
            vm.onHomePaused()
        }
    }

    var lens by rememberSaveable(categoryProfileId) { mutableStateOf(HomeLens.ALL) }
    var groupId by rememberSaveable(categoryProfileId) { mutableStateOf<String?>(null) }
    var cardKey by rememberSaveable(categoryProfileId) { mutableStateOf<String?>(null) }
    var mapId by rememberSaveable(categoryProfileId) { mutableStateOf<String?>(null) }
    var picking by remember(categoryProfileId) { mutableStateOf(false) }
    var extra by remember(categoryProfileId) { mutableStateOf<HomeCollection?>(null) }
    val catalog = remember(continueWatching, myList, generatedCategories, tmdbRows, rowStates, seed) {
        homeCollections(HomeLens.ALL, continueWatching, myList, generatedCategories, tmdbRows, rowStates, seed)
    }
    val all = remember(catalog, extra) { (catalog + listOfNotNull(extra)).distinctBy { it.id } }
    val groups = remember(lens, all, seed) {
        if (lens == HomeLens.ALL) all
        else homeCollections(lens, continueWatching, myList, generatedCategories, tmdbRows, rowStates, seed)
    }
    val titles = remember(groups) { groups.flatMap { group -> group.cards.map { OrbitNode(group, it) } } }
    val atlas = remember(all) { all.map { OrbitNode(it) } }
    val nodes = if (picking) atlas else titles
    val index = remember(nodes, picking, mapId, groupId, cardKey) {
        val selected = if (picking) mapId else groupId
        nodes.indexOfFirst { it.group.id == selected && (picking || cardKey == null || it.card?.key == cardKey) }
            .takeIf { it >= 0 } ?: nodes.indexOfFirst { it.group.id == selected }.coerceAtLeast(0)
    }
    val node = nodes.getOrNull(index)
    val group = node?.group
    val current = node?.card
    // Always bind actions to the current card. Enrichment and artwork can arrive later.
    val item = current?.item?.let { base ->
        hero?.takeIf { it.id == base.id && it.type == base.type }?.let { enriched ->
            if (base.backdropUrl == null || base.backdropUrl == enriched.backdropUrl) enriched
            else enriched.copy(backdropUrl = base.backdropUrl)
        } ?: base
    }
    val saved = remember(myList, item?.id, item?.type) {
        item != null && myList.any { it.id == item.id && it.type == item.type }
    }
    val related = remember(item, catalog, continueWatching, myList) {
        if (item == null || group?.category != null) null else
            relatedShelf(MediaDetails(item), catalog.filter { it.id.startsWith("discover:") },
                myList + continueWatching.map { it.item })
    }
    val actions = remember { FocusRequester() }
    val orbit = remember { FocusRequester() }
    val collections = remember { FocusRequester() }
    val lenses = remember { HomeLens.entries.associateWith { FocusRequester() } }
    var focusOrbit by remember { mutableStateOf(false) }

    fun filter(newLens: HomeLens) {
        groupId = null
        cardKey = null
        lens = newLens
        picking = false
        focusOrbit = true
    }
    fun jump(id: String) {
        if (groups.none { it.id == id }) lens = HomeLens.ALL
        groupId = id
        cardKey = null
        picking = false
        focusOrbit = true
    }
    fun toggleMap() {
        if (!picking) mapId = group?.id
        picking = !picking
        focusOrbit = true
    }
    fun open() {
        if (group == null) return
        // A rapid arrow + OK may arrive before the next frame. Read the latest
        // keyed selection, never the previous frame's artwork or episode.
        if (picking) jump(mapId?.takeIf { id -> atlas.any { it.group.id == id } } ?: group.id)
        else {
            val selected = titles.firstOrNull { it.group.id == groupId && it.card?.key == cardKey }?.card
                ?: current ?: return
            val exact = selected.queued?.playTarget() ?: selected.resume?.target
            if (exact != null) onPlay(exact) else vm.play(selected.item, onPlay)
        }
    }
    fun options() {
        if (group == null || current == null) return
        if (group.category != null && current.queued != null) categoryActions = group.category to current.queued
        else vm.openActions(current.item, group.source,
            current.resume.takeIf { group.source == ActionsSource.CONTINUE_WATCHING })
    }
    fun queue(shuffle: Boolean) {
        group?.category?.let { category ->
            vm.playCategory(category, shuffle, onPlay)
        }
    }
    fun delete() {
        categoryDeleteError = null
        categoryToDelete = group?.category
    }
    BackHandler(enabled = picking) { toggleMap() }
    LaunchedEffect(current?.item) { vm.onHeroCandidateFocused(current?.item) }
    LaunchedEffect(node != null, focusOrbit, categoryDialog) {
        if (node != null && !categoryDialog && (focusOrbit || !vm.initialFocusPlaced)) {
            withFrameNanos { }
            if (orbit.requestFocus()) vm.initialFocusPlaced = true
            focusOrbit = false
        }
    }

    Box(Modifier.fillMaxSize().background(Ink).onPreviewKeyEvent { event ->
        if (event.type == KeyEventType.KeyUp && event.nativeKeyEvent.keyCode in setOf(
                android.view.KeyEvent.KEYCODE_VOICE_ASSIST, android.view.KeyEvent.KEYCODE_SEARCH)) {
            categoryDialog = true
            true
        } else false
    }) {
        HeroBackdrop(item?.backdropUrl ?: item?.posterUrl ?: node?.art)
        NightSky(Modifier.align(Alignment.CenterEnd).fillMaxWidth(.66f).fillMaxHeight())
        Column(Modifier.fillMaxSize()) {
            HomeTopBar(
                lens = lens, onLens = { filter(it) }, mapOpen = picking, onCollections = { toggleMap() },
                onCreate = { vm.categoryError.value = null; categoryDialog = true },
                profile = activeProfile, onProfile = onProfile,
                lensFocus = lenses, collectionsFocus = collections, createFocus = createCategoryFocus,
                playFocus = orbit.takeIf { node != null },
            )
            if (node != null && group != null) {
                Row(Modifier.fillMaxWidth().weight(1f).padding(end = 34.dp)) {
                    val left = Modifier.fillMaxHeight().weight(.46f)
                    if (picking) {
                        CollectionBillboard(group, actions, orbit, lenses.getValue(lens),
                            { open() }, { queue(it) }, { delete() }, left)
                    } else if (item != null) {
                        HeroBillboard(
                            item = item, card = current, inMyList = saved, group = group,
                            detailsFocus = actions, orbitFocus = orbit, collectionsFocus = collections,
                            onRelated = related?.let { matches ->
                                {
                                    extra = matches
                                    jump(matches.id)
                                }
                            },
                            onOptions = { options() },
                            onQueue = { queue(it) }, onDelete = { delete() },
                            onPlay = { open() }, onDetails = { onItemClick(item) },
                            onToggleMyList = { vm.toggleMyList(item) }, modifier = left,
                        )
                    }
                    Orrery(
                        nodes = nodes, index = index, mapOpen = picking,
                        focus = orbit, actionsFocus = actions,
                        onSelect = { selected ->
                            if (picking) mapId = selected.group.id
                            else {
                                groupId = selected.group.id
                                cardKey = selected.card?.key
                            }
                        },
                        onOpen = { open() },
                        onHold = { if (picking) jump(group.id) else options() },
                        modifier = Modifier.weight(.54f).fillMaxHeight(),
                    )
                }
                Text(if (picking) "↑ ↓   Browse collections      ·      OK   Explore      ·      Back   Titles"
                    else "←   Details      ·      ↑ ↓   Browse      ·      OK   ${if (current?.resume == null) "Play" else "Resume"}      ·      Hold OK   Options",
                    style = MaterialTheme.typography.labelSmall, color = Haze.copy(.77f),
                    modifier = Modifier.align(Alignment.CenterHorizontally).padding(top = 8.dp, bottom = 21.dp))
            } else Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                when {
                    lens == HomeLens.SAVED -> EmptyHomeLens("Your list is empty", "Save a title from Details to find it here.")
                    homeUnavailable && generatedCategories.isEmpty() -> HomeUnavailableState(vm::retryFailedRows)
                    tmdbRows.isEmpty() || tmdbRows.any { rowStates[it.id] == null || rowStates[it.id] == RowUiState.Loading } ->
                        Text("Loading collections…", color = Haze, style = MaterialTheme.typography.titleMedium)
                    else -> EmptyHomeLens("Nothing here yet", "Choose another filter or browse all collections.")
                }
            }
        }
        if (queuePreparing || queueError != null) {
            QueuePreparationDialog(queuePreparing, queueError, vm::dismissQueuePreparation)
        }
        if (categoryDialog) CreateCategoryDialog(categoryBusy, categoryError,
            onCreate = { prompt -> vm.createCategory(prompt) { created ->
                categoryDialog = false
                filter(HomeLens.ALL)
                jump(HomeCollection.categoryId(created.id))
            } },
            onDismiss = { categoryDialog = false })
        categoryActions?.let { (category, item) ->
            MediaActionsSheet(title = item.title,
                subtitle = item.episodeTitle,
                actions = buildList {
                    add(MediaAction(Icons.Filled.PlayArrow, "Play") { onPlay(item.playTarget()) })
                    add(MediaAction(Icons.Outlined.Info, "Go to details") { onItemClick(item.mediaItem()) })
                    add(MediaAction(Icons.Filled.Delete, "Delete category") {
                        categoryDeleteError = null
                        categoryToDelete = category
                    })
                }, onDismiss = { categoryActions = null })
        }
        categoryToDelete?.let { category ->
            DeleteCategoryDialog(title = category.title, deleting = categoryDeleting, error = categoryDeleteError,
                onDismiss = { categoryToDelete = null },
                onDelete = {
                    if (!categoryDeleting) {
                        categoryDeleting = true
                        categoryDeleteError = null
                        vm.removeCategory(category.id,
                            onRemoved = {
                                categoryDeleting = false
                                categoryToDelete = null
                                picking = false
                                groupId = null
                                cardKey = null
                                // The deleted rail no longer has a focus target. Restore to
                                // the permanent creation button, never a detached card.
                                restoreCreateFocus = true
                            },
                            onError = { categoryDeleting = false; categoryDeleteError = it })
                    }
                })
        }
        // Long-press context menu. Renders in its own window, so the LazyColumn keeps
        // its scroll/focus state and the long-pressed card regains focus on dismiss.
        actionsFor?.let { subject ->
            MediaActionsSheet(
                title = subject.item.title,
                // Continue Watching long-presses carry their progress line
                // ("S4 E5 · 41m left") into the sheet header.
                subtitle = subject.cwEntry?.label,
                actions = homeMediaActions(subject, vm, onItemClick, onPlay),
                onDismiss = vm::dismissActions,
            )
        }


    }
}

/**
 * Builds the action set for a long-pressed Home card. The My List label uses the
 * membership resolved by [HomeViewModel.openActions] before the sheet opened.
 */
private fun homeMediaActions(
    subject: ActionsFor,
    vm: HomeViewModel,
    onItemClick: (MediaItem) -> Unit,
    onPlay: (PlayTarget) -> Unit,
): List<MediaAction> {
    val item = subject.item
    val isShow = item.type == MediaType.SHOW
    val myListToggle = MediaAction(
        icon = if (subject.inMyList) Icons.Filled.Remove else Icons.Filled.Add,
        label = if (subject.inMyList) "Remove from My List" else "Add to My List",
    ) { vm.toggleMyList(item) }
    val goToDetails = MediaAction(icon = Icons.Outlined.Info, label = "Go to details") {
        onItemClick(item)
    }
    // Plain target: shows resolve to the next unwatched episode downstream.
    val play = MediaAction(icon = Icons.Filled.PlayArrow, label = "Play") {
        onPlay(PlayTarget(mediaId = item.id, type = item.type))
    }
    val cwEntry = subject.cwEntry
    return when {
        subject.source == ActionsSource.CONTINUE_WATCHING && cwEntry != null -> buildList {
            add(MediaAction(icon = Icons.Filled.PlayArrow, label = "Resume") {
                onPlay(cwEntry.target)
            })
            add(
                MediaAction(
                    icon = Icons.Filled.Replay,
                    label = if (isShow) "Start episode over" else "Start over",
                ) { vm.startOver(cwEntry, onPlay) }
            )
            add(goToDetails.copy(label = if (isShow) "Go to show" else "Go to movie"))
            add(
                MediaAction(
                    icon = Icons.Filled.Close,
                    label = "Remove from Continue Watching",
                    destructive = true,
                ) { vm.removeFromContinueWatching(item) }
            )
            if (isShow) {
                add(
                    MediaAction(
                        icon = Icons.Filled.Delete,
                        label = "Clear watch progress",
                        destructive = true,
                    ) { vm.clearAllProgress(item) }
                )
            }
            add(myListToggle)
        }
        subject.source == ActionsSource.MY_LIST -> listOf(
            goToDetails,
            play,
            MediaAction(
                icon = Icons.Filled.Delete,
                label = "Remove from My List",
                destructive = true,
            ) { vm.removeFromMyList(item) },
        )
        else -> listOf(goToDetails, play, myListToggle)
    }
}

/**
 * Full-screen friendly failure state: every TMDB row failed and there is no local
 * data to fall back on. Keeps the top bar reachable and focuses Retry by default.
 */
@Composable
private fun HomeUnavailableState(
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val retryFocusRequester = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { retryFocusRequester.requestFocus() } }
    Column(modifier = modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Text(
            text = "Can't reach TMDB right now",
            style = MaterialTheme.typography.headlineMedium,
            color = VelvetColors.TextPrimary,
        )
        Spacer(Modifier.height(8.dp))
        Text(
            text = "Check your connection, then try again.",
            style = MaterialTheme.typography.bodyMedium,
            color = VelvetColors.TextSecondary,
        )
        Spacer(Modifier.height(22.dp))
        Button(
            onClick = onRetry,
            colors = velvetButtonColors(),
            modifier = Modifier.focusRequester(retryFocusRequester),
        ) {
            Icon(
                imageVector = Icons.Filled.Refresh,
                contentDescription = null,
                modifier = Modifier.size(16.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text("Retry", style = MaterialTheme.typography.labelLarge)
        }
    }
}

@Composable
private fun EmptyHomeLens(title: String, subtitle: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text(title, color = Pearl, style = MaterialTheme.typography.headlineMedium)
        Spacer(Modifier.height(8.dp))
        Text(subtitle, color = Haze, style = MaterialTheme.typography.bodyMedium)
    }
}
