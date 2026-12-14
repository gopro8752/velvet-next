package tv.velvet.ui.home

import org.junit.Assert.*
import org.junit.Test
import tv.velvet.data.categories.Category
import tv.velvet.data.categories.CategoryItem
import tv.velvet.data.model.MediaDetails
import tv.velvet.data.model.MediaItem
import tv.velvet.data.model.MediaType
import tv.velvet.data.model.PlayTarget
import tv.velvet.data.model.RowSpec
import tv.velvet.data.model.RowStyle

class HomeCollectionsTest {
    private val film = MediaItem(8, MediaType.MOVIE, "North")
    private val series = MediaItem(8, MediaType.SHOW, "South")
    private val progress = ContinueWatchingUi(series, .5f, "S2 E3", PlayTarget(8, MediaType.SHOW, 2, 3))
    private val episode = CategoryItem(8, "show", "South", season = 1, episode = 4)
    private val category = Category("one", "Friday", listOf(
        episode, CategoryItem(8, "movie", "North"), episode.copy(episode = 7)))
    private val specs = listOf("second", "loading", "empty", "failed", "first")
        .map { RowSpec(it, it, RowStyle.LANDSCAPE) }
    private val states = mapOf(
        "first" to RowUiState.Loaded(listOf(film)),
        "second" to RowUiState.Loaded(listOf(series)),
        "empty" to RowUiState.Loaded(emptyList()),
        "failed" to RowUiState.Failed,
    )
    private fun shelves(lens: HomeLens) =
        homeCollections(lens, listOf(progress), listOf(film, series), listOf(category), specs, states)

    @Test fun resumeWinsAndDiscoveryKeepsConfiguredOrder() {
        val rows = shelves(HomeLens.ALL)
        assertEquals(listOf("resume", "list", "category:one", "discover:second", "discover:first"), rows.map { it.id })
        assertEquals(progress.target, rows.first().cards.single().resume?.target)
        assertEquals(category, rows[2].category)
    }

    @Test fun sameNumericMovieAndShowIdsKeepIndependentTargets() {
        val saved = shelves(HomeLens.SAVED).single()
        assertEquals(ActionsSource.MY_LIST, saved.source)
        assertNull(saved.cards.first().resume)
        assertEquals(progress, saved.cards.last().resume)
        assertEquals(2, saved.cards.distinctBy { it.key }.size)
        assertTrue(homeCollections(HomeLens.SAVED, listOf(progress), emptyList(), listOf(category), specs, states).isEmpty())
    }

    @Test fun filteredQueueKeepsEpisodeIdentityAndMatchesVisibleCards() {
        val rows = shelves(HomeLens.SERIES)
        val row = rows.single { it.category != null }
        assertTrue(rows.flatMap { it.cards }.all { it.item.type == MediaType.SHOW })
        assertEquals(2, row.cards.distinctBy { it.key }.size)
        assertEquals(listOf(4, 7), row.cards.map { it.queued?.playTarget()?.episode })
        assertEquals(row.cards.map { it.queued }, row.category?.items)
        assertTrue(row.cards.all { it.resume == null })
        assertEquals(3, category.items.size)
    }

    @Test fun movieLensSkipsShowOnlyShelvesAndAbsentCategories() {
        val movies = shelves(HomeLens.MOVIES)
        assertEquals(listOf("list", "category:one", "discover:first"), movies.map { it.id })
        assertTrue(movies.all { it.cards.single().item == film })
        assertTrue(homeCollections(HomeLens.ALL, emptyList(), emptyList(), emptyList(), emptyList(), emptyMap()).isEmpty())
    }

    @Test fun relatedTitlesArePersonalUnwatchedAndAlreadyInDiscovery() {
        val recent = series.copy(genres = listOf("Comedy"))
        val available = (11..17).map { recent.copy(id = it) }
        val catalog = mapOf("first" to RowUiState.Loaded(available))
        val seed = MediaDetails(recent, similar = listOf(available.last(), series.copy(id = 99)))
        val rows = homeCollections(HomeLens.ALL, listOf(progress), listOf(available.first()), emptyList(), specs, catalog, seed)
        val picks = rows.single { it.id.startsWith("related:") }
        assertEquals(17, picks.cards.first().item.id)
        assertEquals((12..17).toSet(), picks.cards.map { it.item.id }.toSet())
        val other = homeCollections(HomeLens.ALL, emptyList(), listOf(film), emptyList(), specs, catalog, seed)
        assertFalse(other.any { it.id.startsWith("related:") })
    }

    @Test fun orbitalNavigationWrapsAndNeverDuplicatesSmallGroups() {
        for (size in 1..40) {
            val collection = HomeCollection("one", "Friday", List(size) { HomeCard(film.copy(id = it + 1)) })
            val nodes = collection.cards.map { OrbitNode(collection, it) }
            for (i in nodes.indices) {
                val window = orbitWindow(nodes, i)
                assertEquals(nodes[i], window[0])
                assertEquals(minOf(8, size), window.values.distinctBy { it.id }.size)
                if (size > 1) assertEquals(nodes[(i + 1) % size], window[1])
                if (size > 2) assertEquals(nodes[(i + size - 1) % size], window[-1])
            }
        }
    }
}
