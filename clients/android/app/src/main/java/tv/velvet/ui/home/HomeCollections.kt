package tv.velvet.ui.home

import tv.velvet.data.categories.Category
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.model.MediaDetails
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import tv.velvet.data.model.RowSpec

internal enum class HomeLens(val label: String, val type: MediaType? = null) {
    ALL("All"), MOVIES("Movies", MediaType.MOVIE), SERIES("Series", MediaType.SHOW), SAVED("My List");

    fun accepts(item: MediaItem) = type == null || item.type == type
}

/** A card retains the exact resume/episode target even when several cards share one show. */
internal data class HomeCard(
    val item: MediaItem,
    val resume: ContinueWatchingUi? = null,
    val queued: CategoryItem? = null,
) {
    val key = queued?.key ?: "${item.type.key}:${item.id}"
    val subtitle = resume?.label ?: queued?.episode?.let {
        listOfNotNull("S${queued.season} E$it", queued.episodeTitle?.takeIf(String::isNotBlank)).joinToString("  ·  ")
    }
}

internal data class HomeCollection(
    val id: String,
    val title: String,
    val cards: List<HomeCard>,
    val category: Category? = null,
) {
    val source get() = when (id) {
        RESUME -> ActionsSource.CONTINUE_WATCHING
        LIST -> ActionsSource.MY_LIST
        else -> ActionsSource.ROW
    }

    companion object {
        const val RESUME = "resume"
        const val LIST = "list"
        fun categoryId(id: String) = "category:$id"
    }
}

/** Personal collections first. Discovery keeps the user's seasonal and Settings ordering. */
internal fun homeCollections(
    lens: HomeLens,
    resumes: List<ContinueWatchingUi>,
    saved: List<MediaItem>,
    categories: List<Category>,
    rows: List<RowSpec>,
    states: Map<String, RowUiState>,
    seed: MediaDetails? = null,
): List<HomeCollection> = buildList {
    val resumeById = resumes.associateBy { it.item.type to it.item.id }
    fun card(item: MediaItem) = HomeCard(item, resumeById[item.type to item.id])
    if (lens != HomeLens.SAVED) {
        val matches = resumes.filter { lens.accepts(it.item) }
        if (matches.isNotEmpty()) add(HomeCollection(HomeCollection.RESUME, "Continue Watching", matches.map { HomeCard(it.item, it) }))
    }
    val list = saved.filter(lens::accepts)
    if (list.isNotEmpty()) add(HomeCollection(HomeCollection.LIST, "My List", list.map(::card)))
    if (lens == HomeLens.SAVED) return@buildList
    for (category in categories) {
        val matching = category.items.filter { lens.type == null || it.type == lens.type.key }
        if (matching.isEmpty()) continue
        // Play All and Shuffle operate on exactly the titles visible through this lens.
        add(HomeCollection(HomeCollection.categoryId(category.id), category.title,
            matching.map { HomeCard(it.mediaItem(), queued = it) }, category.copy(items = matching)))
    }
    val discovery = rows.mapNotNull { row ->
        val available = (states[row.id] as? RowUiState.Loaded)?.items ?: return@mapNotNull null
        val cards = available.filter(lens::accepts).map(::card)
        if (cards.isEmpty()) null else HomeCollection("discover:${row.id}", row.title, cards)
    }
    val recent = resumes.firstOrNull()?.item ?: saved.firstOrNull()
    if (seed != null && recent != null && lens.accepts(recent) &&
        seed.item.id == recent.id && seed.item.type == recent.type) {
        relatedShelf(seed, discovery, saved + resumes.map { it.item })?.let { add(it) }
    }
    // A mixed Top 10 may contain only one series. Lead a filtered lens with a
    // fuller collection, while preserving every collection and the main Settings order.
    val firstFull = if (lens.type != null) discovery.firstOrNull { it.cards.size >= 4 } else null
    if (firstFull != null) add(firstFull)
    addAll(discovery.filterNot { it === firstFull })
}

/**
 * Reuse the resume title's existing metadata. Intersect with discovery so the same
 * profile history and release-availability filters apply, with no extra requests.
 */
internal fun relatedShelf(seed: MediaDetails, discovery: List<HomeCollection>, personal: List<MediaItem>): HomeCollection? {
    val type = seed.item.type
    val seen = personal.filter { it.type == type }.mapTo(hashSetOf(seed.item.id)) { it.id }
    val similar = seed.similar.filter { it.type == type }.mapTo(hashSetOf()) { it.id }
    val genres = seed.item.genres.toSet()
    val matches = discovery.asSequence()
        .filterNot { it.id == "discover:in_theaters" || it.id == "discover:coming_soon" }
        .flatMap { it.cards.asSequence() }.map { it.item }
        .filter { it.type == type && it.id !in seen }
        .mapNotNull { item ->
            val affinity = (if (item.id in similar) 5 else 0) + item.genres.count { it in genres }
            if (affinity > 0) item to affinity else null
        }
        .sortedByDescending { it.second }
        .take(12)
        .map { HomeCard(it.first.copy(rankInRow = null)) }
        .toList()
    if (matches.size < 4) return null
    return HomeCollection("related:${type.key}:${seed.item.id}", "More like ${seed.item.title}", matches)
}

/** One continuous sky. Small personal collections borrow neighbours without
 * duplicating a title or losing which collection owns its actions. */
internal data class OrbitNode(val group: HomeCollection, val card: HomeCard? = null) {
    val id = if (card == null) "map:${group.id}" else "${group.id}/${card.key}"
    val label = card?.item?.title ?: group.title
    private val artworkItem = (card ?: group.cards.first()).item
    val art = artworkItem.backdropUrl ?: artworkItem.posterUrl
    val portrait = artworkItem.posterUrl ?: art
    val progress = card?.resume?.progressFraction
}

internal fun orbitWindow(nodes: List<OrbitNode>, selected: Int): Map<Int, OrbitNode> {
    if (nodes.isEmpty()) return emptyMap()
    val offsets = listOf(0, 1, -1, 2, -2, 3, -3, 4)
    return offsets.take(nodes.size).associateWith { offset ->
        nodes[Math.floorMod(selected + offset, nodes.size)]
    }
}
