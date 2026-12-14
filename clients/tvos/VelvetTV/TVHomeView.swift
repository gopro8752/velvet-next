import SwiftUI
import SwiftData

struct TVHomeView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var vm: HomeViewModel?
    private var profileID: String { settings.activeProfileId ?? ProfileStore.defaultId }

    var body: some View {
        ZStack {
            VelvetColors.background.ignoresSafeArea()
            if let vm { TVHomeContent(vm: vm, profileID: profileID).id(profileID) }
            else { ProgressView().tint(VelvetColors.accent) }
        }
        .task(id: TVServiceConfiguration(settings)) {
            vm = HomeViewModel(tmdb: container.tmdb, settings: settings,
                               playback: container.playback, companion: container.companion)
        }
        .onAppear {
            container.sync.setHomeVisible(true)
            container.sync.pullNow()
            vm?.onHomeAppear()
        }
        .onDisappear { container.sync.setHomeVisible(false) }
        .onChange(of: scenePhase) { _, phase in
            container.sync.setHomeVisible(phase == .active)
            if phase == .active { container.sync.pullNow(); vm?.onHomeAppear() }
        }
        .onChange(of: profileID) { _, _ in vm?.refreshHiddenKeys(); vm?.reloadProfileCategories() }
    }
}

private struct TVHomeContent: View {
    @ObservedObject var vm: HomeViewModel
    @EnvironmentObject private var profiles: ProfileStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Lens: String, CaseIterable {
        case all = "All", movies = "Movies", series = "Series", saved = "My List"

        func includes(_ item: MediaItem) -> Bool {
            switch self {
            case .movies: item.type == .movie
            case .series: item.type == .show
            case .all, .saved: true
            }
        }
    }

    private enum Control: Hashable {
        case play, details, list, create, profile, browse, core, open
        case lens(Lens)
        case moon(Int)
        case queue(String, String)
    }

    private struct Tile: Identifiable {
        let item: MediaItem
        var resume: ContinueWatchingEntry?
        var episode: HomeCategoryItem?
        var id: String { episode?.id ?? mediaKey }
        var mediaKey: String { "\(item.type.rawValue):\(item.id)" }
        var artwork: URL? { episode?.stillUrl ?? item.backdropUrl ?? item.posterUrl }
        var subtitle: String? { episode?.episodeLabel ?? resume?.label }

        @MainActor func target(_ vm: HomeViewModel) -> PlayTarget {
            if let episode, episode.season != nil { return episode.target }
            return resume?.target ?? vm.playTarget(for: item)
        }
    }

    private struct Shelf: Identifiable {
        let id: String
        let title: String
        let cards: [Tile]
        var category: HomeCategory? = nil
    }

    @State private var lens = Lens.all
    @State private var selectedShelf: String?
    @State private var selectedTile: String?
    @State private var showingMap = false
    @State private var mappedShelf: String?
    @State private var priorLens = Lens.all
    @Namespace private var scope
    @State private var initialFocusPlaced = false
    @State private var enriched: MediaDetails?
    @FocusState private var focus: Control?
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Query private var progressRows: [WatchProgress]
    @Query private var listRows: [MyListItem]
    @State private var presentation: TVPlaybackPresentation?
    @State private var detailsItem: MediaItem?
    @State private var showComposer = false
    @State private var deleteCategory: HomeCategory?
    @State private var queueTask: Task<Void, Never>?
    @State private var queueLoading = false
    @State private var queueError: String?

    init(vm: HomeViewModel, profileID: String) {
        self.vm = vm
        _progressRows = Query(filter: #Predicate<WatchProgress> { $0.profileId == profileID },
                              sort: \WatchProgress.updatedAt, order: .reverse)
        _listRows = Query(filter: #Predicate<MyListItem> { $0.profileId == profileID },
                          sort: \MyListItem.addedAt, order: .reverse)
    }
    private var continuing: [ContinueWatchingEntry] { progressRows.compactMap(ContinueWatchingEntry.init) }
    private var list: [MediaItem] { listRows.compactMap(HomeViewModel.mediaItem) }

    /// Keep identities independent of the changing playback position and
    /// metadata. Two episodes of the same show can have different targets.
    private var allShelves: [Shelf] {
        var result = [Shelf]()
        let progress = continuing
        let lookup = Dictionary(progress.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let saved = list
        if !progress.isEmpty {
            result.append(Shelf(id: "watching", title: "Continue Watching",
                                cards: progress.map { Tile(item: $0.item, resume: $0) }))
        }
        if !saved.isEmpty {
            result.append(Shelf(id: "saved", title: "My List", cards: saved.map {
                Tile(item: $0, resume: lookup["\($0.type.rawValue):\($0.id)"])
            }))
        }
        for category in vm.generatedCategories where !category.items.isEmpty {
            result.append(Shelf(id: "category." + category.id, title: category.title,
                                cards: category.items.map { Tile(item: $0.item, episode: $0) },
                                category: category))
        }
        for row in vm.tmdbRows {
            guard case .loaded(let items) = vm.rowStates[row.id], !items.isEmpty else { continue }
            result.append(Shelf(id: row.id, title: row.title, cards: items.map { Tile(item: $0) }))
        }
        return result
    }

    private func filtered(_ all: [Shelf]) -> [Shelf] {
        switch lens {
        case .all: return all
        case .saved: return all.filter { $0.id == "saved" }
        case .movies, .series:
            return all.compactMap { original in
                let cards = original.cards.filter { lens.includes($0.item) }
                guard !cards.isEmpty else { return nil }
                var category = original.category
                category?.items = cards.compactMap(\.episode)
                return Shelf(id: original.id, title: original.title, cards: cards, category: category)
            }
        }
    }

    /// Every lens owns its playback identity. A queue's episode and a resume
    /// for the same show remain different destinations.
    private struct World: Identifiable {
        let shelf: Shelf
        let tile: Tile
        let isMap: Bool
        var id: String { isMap ? "collection:" + shelf.id : shelf.id + ":" + tile.id }
        var label: String { isMap ? shelf.title : tile.item.title }
    }

    private struct Scene {
        let center: World
        let position: Int
        let count: Int
        let neighbors: [World]
        var worlds: [World] { [center] + neighbors }
    }

    private func scene(in shelves: [Shelf]) -> Scene? {
        let selected = showingMap ? mappedShelf : selectedShelf
        let index = shelves.firstIndex { $0.id == selected } ?? 0
        guard !shelves.isEmpty else { return nil }
        let shelf = shelves[index]
        let item = shelf.cards.firstIndex { $0.id == selectedTile } ?? 0
        let center = World(shelf: shelf, tile: shelf.cards[item], isMap: showingMap)
        let count = showingMap ? shelves.count : shelf.cards.count
        let current = showingMap ? index : item
        var neighbors = [World]()
        // Right, Up, Down and three further destinations. A short personal
        // collection can borrow recommendations without changing its queue.
        for delta in [1, -1, 2, -2, 3, -3] {
            let next = (current + delta % count + count) % count
            guard next != current else { continue }
            let group = showingMap ? shelves[next] : shelf
            let candidate = World(shelf: group, tile: group.cards[showingMap ? 0 : next], isMap: showingMap)
            if !neighbors.contains(where: { $0.id == candidate.id }) { neighbors.append(candidate) }
        }
        if !showingMap, neighbors.count < 6 {
            var seen = Set(([center] + neighbors).map(\.tile.id))
            for step in 1..<shelves.count {
                let other = shelves[(index + step) % shelves.count]
                if let candidate = other.cards.first(where: { !seen.contains($0.id) }) {
                    neighbors.append(World(shelf: other, tile: candidate, isMap: false))
                    seen.insert(candidate.id)
                }
                if neighbors.count == 6 { break }
            }
        }
        return Scene(center: center, position: current + 1, count: count, neighbors: neighbors)
    }

    private var motion: Animation? {
        reduceMotion ? nil : .spring(response: 0.54, dampingFraction: 0.87)
    }

    var body: some View {
        let all = allShelves
        let scene = scene(in: filtered(all))
        let card = scene?.center.tile
        let details = matchingDetails(card)
        return ZStack(alignment: .topLeading) {
            TVHomeBackdrop(url: card?.episode?.stillUrl ?? card?.item.backdropUrl
                           ?? details?.item.backdropUrl ?? card?.item.posterUrl, isMap: showingMap)
            if let scene {
                orrery(scene, details: details)
                inspector(scene, details: details)
                    .frame(width: 770, height: 816, alignment: .leading)
                    .position(x: 481, y: 546)
            } else { emptyState }
            topBar
            if scene != nil { remoteHints }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .focusScope(scope)
        .onExitCommand(perform: showingMap ? closeMap : nil)
        .onChange(of: focus) { old, new in
            // The system handles directional hit testing. Re-centering moves
            // only the artwork, never the actual Siri Remote focus targets.
            if case .moon(let slot) = new, let scene, scene.neighbors.indices.contains(slot) {
                choose(scene.neighbors[slot])
                focus = .core
            } else if old == .core && new == .list && !showingMap {
                focus = .details
            }
        }
        .task(id: card?.mediaKey) {
            guard let card else { return }
            if !initialFocusPlaced {
                initialFocusPlaced = true
                focus = .core
            }
            try? await Task.sleep(for: .milliseconds(170))
            guard !Task.isCancelled, let details = try? await container.tmdb.details(
                id: card.item.id, type: card.item.type), !Task.isCancelled else { return }
            enriched = details
        }
        .onChange(of: vm.generatedCategories.map(\.id)) { old, current in
            // Loading another profile's saved collections must never displace
            // its latest Continue Watching entry.
            guard showComposer, let added = current.first, !old.contains(added) else { return }
            lens = .all
            showingMap = false
            selectedTile = nil
            selectedShelf = "category." + added
        }
        .navigationDestination(for: MediaItem.self) { TVDetailsView(item: $0) }
        .navigationDestination(item: $detailsItem) { TVDetailsView(item: $0) }
        .fullScreenCover(item: $presentation) { entry in
            TVPlayerSessionHost(target: entry.target, queue: entry.queue)
        }
        .sheet(isPresented: $showComposer) { TVCreateCategoryView(vm: vm) }
        .confirmationDialog("Delete this category?", isPresented: Binding(
            get: { deleteCategory != nil }, set: { if !$0 { deleteCategory = nil } }
        ), titleVisibility: .visible) {
            Button("Delete category", role: .destructive) {
                if let category = deleteCategory { vm.removeCategory(category.id) }
                deleteCategory = nil
            }
            Button("Cancel", role: .cancel) { deleteCategory = nil }
        } message: { Text("This removes the category from your profile.") }
        .alert("Couldn't start this category", isPresented: Binding(
            get: { queueError != nil }, set: { if !$0 { queueError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(queueError ?? "") }
        .overlay { if queueLoading { queueOverlay } }
        .onDisappear { queueTask?.cancel(); queueTask = nil; queueLoading = false }
    }

    private func matchingDetails(_ card: Tile?) -> MediaDetails? {
        guard let card, let enriched, card.item.type == enriched.item.type, card.item.id == enriched.item.id else { return nil }
        return enriched
    }

    private func choose(_ world: World) {
        if showingMap {
            mappedShelf = world.shelf.id
        } else {
            selectedShelf = world.shelf.id
            selectedTile = world.tile.id
        }
    }

    private func openMap() {
        priorLens = lens
        mappedShelf = selectedShelf
        lens = .all
        showingMap = true
        focus = .core
    }

    private func closeMap() {
        lens = priorLens
        showingMap = false
        focus = .core
    }

    private func activate(_ world: World, unavailable: Bool) {
        if showingMap {
            selectedShelf = world.shelf.id
            selectedTile = world.tile.id
            showingMap = false
            focus = .core
        } else if unavailable || world.shelf.id == "coming_soon" || world.shelf.id == "in_theaters" {
            detailsItem = world.tile.item
        } else {
            presentation = TVPlaybackPresentation(target: world.tile.target(vm))
        }
    }

    private var topBar: some View {
        HStack(spacing: 22) {
            Text("VELVET").font(VelvetFont.display(36, .semibold)).tracking(11)
                .foregroundStyle(VelvetColors.textPrimary)
                .padding(.trailing, 20)
            Button {
                if showingMap { closeMap() } else { openMap() }
            } label: {
                Label(showingMap ? "Back to titles" : "Collections", systemImage: showingMap ? "arrow.left" : "circle.hexagongrid")
                    .padding(.horizontal, 26).frame(height: 62)
            }
            .buttonStyle(TVHomePill(outlined: true))
            .focused($focus, equals: .browse)
            .accessibilityIdentifier("home.collections")
            Spacer()
            filters
            Spacer()
            Button { showComposer = true } label: {
                Image(systemName: "plus").font(.system(size: 31, weight: .medium))
                    .frame(width: 64, height: 64)
            }
            .buttonStyle(TVHomePill(outlined: true))
            .accessibilityLabel("Create category")
            .accessibilityIdentifier("home.createCategory")
            .focused($focus, equals: .create)
            .overlay(alignment: .bottom) {
                if focus == .create {
                    Text("Create category").font(VelvetFont.body(21, .medium))
                        .foregroundStyle(.white).shadow(radius: 3)
                        .fixedSize().offset(y: 40).accessibilityHidden(true)
                }
            }
            if let profile = profiles.activeProfile {
                Button { settings.profilePickerRequested = true } label: {
                    Text(profile.initial).font(VelvetFont.display(28, .semibold))
                        .foregroundStyle(VelvetColors.textPrimary)
                        .frame(width: 60, height: 60)
                        .background(Color(hex: profile.color.profileColorHex), in: Circle())
                }
                .buttonStyle(TVHomePill())
                .accessibilityLabel("Switch profile, \(profile.name)")
                .accessibilityIdentifier("home.profile")
                .focused($focus, equals: .profile)
            }
        }
        .padding(.horizontal, TVLayout.edge)
        .padding(.top, 51)
        .focusSection()
        .onMoveCommand { direction in
            if direction == .down { focus = showingMap ? .open : .details }
        }
    }

    private var remoteHints: some View {
        HStack(spacing: 32) {
            Label("Browse", systemImage: "arrow.up.arrow.down")
            Label(showingMap ? "Open collection" : "Play", systemImage: "circle.inset.filled")
            Label(showingMap ? "Titles" : "Dock", systemImage: "chevron.backward.circle")
        }
        .font(VelvetFont.body(21, .medium))
        .foregroundStyle(VelvetColors.textPrimary.opacity(0.65))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, TVLayout.edge).padding(.bottom, 62)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func inspector(_ scene: Scene, details: MediaDetails?) -> some View {
        let world = scene.center
        let card = world.tile
        let item = details?.item ?? card.item
        let unavailable = details?.digitallyAvailable == false || world.shelf.id == "in_theaters" || world.shelf.id == "coming_soon"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                Circle().fill(tvHomeIris).frame(width: 9, height: 9)
                    .shadow(color: tvHomeIris, radius: 8)
                Text(showingMap ? "Collections" : world.shelf.title)
                    .font(VelvetFont.display(26, .medium))
                    .foregroundStyle(tvHomeIris)
                    .lineLimit(2)
                Text("\(scene.position) / \(scene.count)").font(VelvetFont.body(21, .medium))
                    .monospacedDigit().foregroundStyle(.white.opacity(0.57))
                    .fixedSize()
            }.padding(.bottom, 24)
            if showingMap {
                Text(world.shelf.title).font(VelvetFont.display(76, .semibold))
                    .lineLimit(3).minimumScaleFactor(0.65)
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                Text("\(world.shelf.cards.count) \(world.shelf.cards.count == 1 ? "title" : "titles")")
                    .font(VelvetFont.body(26, .medium)).foregroundStyle(tvHomeIris).padding(.top, 14)
                Text(world.shelf.cards.prefix(4).map { $0.episode?.episodeLabel ?? $0.item.title }.joined(separator: "  ·  "))
                    .lineLimit(3).lineSpacing(7).font(VelvetFont.body(27))
                    .foregroundStyle(VelvetColors.textPrimary.opacity(0.78))
                    .frame(height: 124, alignment: .topLeading).padding(.top, 18)
                Button { activate(world, unavailable: false) } label: {
                    Label("Open collection", systemImage: "arrow.up.right")
                }
                .buttonStyle(TVShieldButtonStyle(kind: .outline))
                .accessibilityIdentifier("home.collection.open")
                .focused($focus, equals: .open)
                .padding(.top, 22)
            } else {
                titleSummary(item, card: card).id(card.id).transition(.opacity)
                HStack(spacing: 20) {
                    if !unavailable {
                        Button { activate(world, unavailable: false) } label: {
                            Label(card.resume == nil ? "Play" : "Resume", systemImage: "play.fill")
                        }
                        .buttonStyle(TVShieldButtonStyle(kind: .prominent))
                        .accessibilityIdentifier("home.heroPlay")
                        .focused($focus, equals: .play)
                    }
                    NavigationLink(value: item) { Label("Details", systemImage: "info.circle") }
                        .buttonStyle(TVShieldButtonStyle(kind: .outline))
                        .accessibilityIdentifier("home.heroDetails")
                        .focused($focus, equals: .details)
                    let saved = listRows.contains { $0.mediaId == item.id && $0.typeKey == item.type.rawValue }
                    Button { vm.toggleMyList(item) } label: {
                        Label(saved ? "In My List" : "My List", systemImage: saved ? "checkmark" : "plus")
                    }
                    .buttonStyle(TVShieldButtonStyle(kind: .outline))
                    .accessibilityIdentifier("home.heroList")
                    .focused($focus, equals: .list)
                }
                .padding(.top, 32)
                .focusSection()
            }
            if let category = world.shelf.category {
                HStack(spacing: 14) {
                    queueButton("Play all", id: world.shelf.id) { start(category, shuffle: false) }
                    queueButton("Shuffle", id: world.shelf.id) { start(category, shuffle: true) }
                    queueButton("Delete", id: world.shelf.id) { deleteCategory = category }
                        .accessibilityLabel("Delete \(category.title)")
                }.padding(.top, 20).focusSection()
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: world.id)
    }

    private var filters: some View {
        HStack(spacing: 4) {
            ForEach(Lens.allCases, id: \.self) { choice in
                Button {
                    if showingMap {
                        mappedShelf = nil
                    } else {
                        selectedShelf = nil
                        selectedTile = nil
                    }
                    lens = choice
                } label: {
                    Text(choice.rawValue).padding(.horizontal, 22).frame(height: 58)
                }
                .buttonStyle(TVHomePill(selected: choice == lens))
                .focused($focus, equals: .lens(choice))
                .accessibilityAddTraits(choice == lens ? [.isSelected] : [])
                .accessibilityIdentifier("home.lens." + choice.rawValue)
            }
        }
        .padding(6)
        .background(VelvetColors.background.opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1.5))
        .focusSection()
    }

    private func titleSummary(_ item: MediaItem, card: Tile) -> some View {
        let runtime = item.runtimeMinutes.flatMap { $0 > 0 ? DetailsFormat.runtime($0) : nil }
        let parts = [item.year, item.type == .movie ? "Movie" : "Series", runtime].compactMap { $0 } + item.genres.prefix(1)
        let description = card.episode?.episodeLabel ?? [card.resume?.label, item.overview].compactMap { $0 }.joined(separator: "   ·   ")
        return VStack(alignment: .leading, spacing: 0) {
            TVTitleArtwork(item: item, width: 734, height: 176)
            HStack(spacing: 20) {
                if let rating = item.rating, rating > 0 {
                    Text("★ " + String(format: "%.1f", rating)).foregroundStyle(tvHomeIris)
                }
                Text(parts.joined(separator: "  ·  "))
            }
            .font(VelvetFont.body(25, .medium)).foregroundStyle(VelvetColors.textPrimary)
            .lineLimit(1).frame(height: 36).padding(.top, 24)
            Text(description).font(VelvetFont.body(27))
                .foregroundStyle(VelvetColors.textPrimary.opacity(0.84)).lineSpacing(6)
                .shadow(color: VelvetColors.background.opacity(0.85), radius: 4, y: 2)
                .lineLimit(3).frame(height: 116, alignment: .topLeading)
                .padding(.top, 22)
        }
        .frame(maxWidth: 736, alignment: .leading)
    }

    private func queueButton(_ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(label).padding(.horizontal, 28).frame(height: 62) }
            .buttonStyle(TVHomePill(outlined: true))
            .focused($focus, equals: .queue(id, label))
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 32) {
            if lens == .saved {
                TVEmptyState(symbol: "bookmark", title: "Your list is empty",
                             message: "Add a title from Details to find it here.")
            } else if vm.allRowsFailed {
                TVEmptyState(symbol: "wifi.exclamationmark", title: "The catalog couldn’t load",
                             message: "Check your server connection in Settings.")
                Button("Try again") { vm.retryFailedRows() }.buttonStyle(TVGlassButtonStyle())
            } else if vm.tmdbRows.contains(where: { if case .loading = vm.rowStates[$0.id] { true } else { false } }) {
                ProgressView().controlSize(.large)
            } else {
                TVEmptyState(symbol: "film.stack", title: "Nothing here yet", message: "Try another filter or choose Home rows in Settings.")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var orbitHasFocus: Bool {
        switch focus {
        case .core, .moon: true
        default: false
        }
    }

    private func orrery(_ scene: Scene, details: MediaDetails?) -> some View {
        let center = scene.center
        let item = center.tile.item
        let worlds = scene.worlds
        return ZStack(alignment: .topLeading) {
            TVOrbitPaths()
                .frame(width: 1160, height: 1080)
                .position(x: 1337, y: 546)
            // Stable identities let the actual image travel between orbits.
            ForEach(worlds) { world in
                let index = worlds.firstIndex(where: { $0.id == world.id }) ?? 0
                let point = OrbitPoint.at(index, map: showingMap)
                let active = index == 0
                TVLensArt(url: world.tile.artwork, fallback: world.tile.item.title,
                          isMap: showingMap, active: active, focused: active && focus == .core,
                          progress: world.tile.resume?.progressFraction)
                    .scaleEffect(point.diameter / 480)
                    .position(x: point.x, y: point.y)
                    .zIndex(active ? 1 : 0)
            }
            if showingMap {
                ForEach(Array(scene.neighbors.enumerated()), id: \.element.id) { index, world in
                    let point = OrbitPoint.at(index + 1, map: true)
                    Text(world.shelf.title)
                        .font(VelvetFont.display(21, .medium))
                        .lineLimit(2).multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.93))
                        .shadow(color: .black, radius: 4)
                        .frame(width: 224, height: 60, alignment: .top)
                        .position(x: point.x, y: point.y + point.diameter / 2 + 38)
                }
            }
        }
        .animation(motion, value: center.id)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .overlay(alignment: .topLeading) {
            let main = OrbitPoint.at(0, map: showingMap)
            Button { activate(center, unavailable: details?.digitallyAvailable == false) } label: {
                Circle().fill(.clear).contentShape(Circle()).frame(width: main.diameter, height: main.diameter)
            }
            .buttonStyle(TVOrbitButtonStyle())
            .focusEffectDisabled()
            .prefersDefaultFocus(true, in: scope)
            .focused($focus, equals: .core)
            .accessibilityIdentifier(showingMap ? "home.map.\(center.shelf.id)" : "home.card.\(item.type.rawValue).\(item.id)")
            .accessibilityLabel(showingMap ? "Open \(center.label)" : center.label)
            .accessibilityHint(showingMap ? "Select to browse this collection" : "Select to play. Hold for options.")
            .contextMenu { actions(center) }
            .position(x: main.x, y: main.y)

            ForEach(Array(scene.neighbors.indices), id: \.self) { slot in
                let world = scene.neighbors[slot]
                let point = OrbitPoint.at(slot + 1, map: showingMap)
                Button { choose(world); focus = .core } label: {
                    Circle().fill(.clear).contentShape(Circle()).frame(width: point.diameter, height: point.diameter)
                }
                .buttonStyle(TVOrbitButtonStyle())
                .focusEffectDisabled()
                // Moving across the header should never activate an orbit
                // just because its artwork is near the path to the avatar.
                .disabled(!orbitHasFocus)
                .focused($focus, equals: .moon(slot))
                .accessibilityLabel(world.label)
                .accessibilityIdentifier("home.orbit.\(slot)")
                .position(x: point.x, y: point.y)
            }
        }
    }

    @ViewBuilder
    private func actions(_ world: World) -> some View {
        let item = world.tile.item
        if showingMap {
            Button("Open collection", systemImage: "arrow.up.right") { activate(world, unavailable: false) }
        } else {
            Button("Details", systemImage: "info.circle") { detailsItem = item }
            Button(vm.isInMyList(item) ? "Remove from My List" : "Add to My List", systemImage: "bookmark") {
                vm.toggleMyList(item)
            }
            if let entry = world.tile.resume {
                Button("Start over", systemImage: "arrow.counterclockwise") {
                    presentation = TVPlaybackPresentation(target: vm.startOver(entry))
                }
                Button("Remove from Continue Watching", systemImage: "xmark", role: .destructive) {
                    vm.removeFromContinueWatching(item)
                }
            }
            Button("Collections", systemImage: "circle.hexagongrid") { openMap() }
        }
        if let category = world.shelf.category {
            Button("Play all", systemImage: "play.fill") { start(category, shuffle: false) }
            Button("Shuffle", systemImage: "shuffle") { start(category, shuffle: true) }
            Button("Delete category", systemImage: "trash", role: .destructive) { deleteCategory = category }
        }
    }

    private var queueOverlay: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 28) {
                ProgressView().controlSize(.large)
                Text("Preparing your playlist…").font(VelvetFont.display(32))
                Button("Cancel") { queueTask?.cancel(); queueTask = nil; queueLoading = false }
                    .buttonStyle(TVGlassButtonStyle())
            }.padding(60).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 36))
        }
    }

    private func start(_ category: HomeCategory, shuffle: Bool) {
        guard !queueLoading, vm.canPlayCategory(category) else { return }
        let profile = settings.activeProfileId
        queueLoading = true
        queueTask = Task { @MainActor in
            defer { if !Task.isCancelled { queueLoading = false; queueTask = nil } }
            do {
                let queue = try await container.companion.categoryQueue(category, shuffle: shuffle)
                guard !Task.isCancelled, settings.activeProfileId == profile else { return }
                guard let first = queue.items.first else { queueError = "No playable items were found in this category."; return }
                presentation = TVPlaybackPresentation(target: first.target, queue: queue)
            } catch {
                if !Task.isCancelled { queueError = error.localizedDescription }
            }
        }
    }
}

private let tvHomeIris = Color(hex: 0xC3B5FF)

private struct TVHomePill: ButtonStyle {
    var selected = false
    var outlined = false
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, selected: selected, outlined: outlined)
    }
    private struct Face: View {
        let configuration: ButtonStyleConfiguration
        let selected: Bool
        let outlined: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let base = outlined ? VelvetColors.background.opacity(0.58) : Color.clear
            configuration.label
                .font(VelvetFont.body(25, .medium)).lineLimit(1)
                .foregroundStyle(focused ? VelvetColors.background : selected ? tvHomeIris : VelvetColors.textPrimary)
                .background(focused ? .white : selected ? tvHomeIris.opacity(0.2) : base, in: Capsule())
                .overlay(Capsule().strokeBorder(focused ? tvHomeIris : .white.opacity(outlined ? 0.22 : 0), lineWidth: focused ? 3 : 1.5))
                .scaleEffect(configuration.isPressed ? 0.96 : focused ? 1.04 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
        }
    }
}

/// The custom style draws no system focus rectangle. The photograph's rim
/// shows focus while the transparent button remains a fixed hit target.
private struct TVOrbitButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct OrbitPoint {
    let x, y, diameter: CGFloat

    private static let positions = [
        OrbitPoint(x: 1337, y: 546, diameter: 468),
        OrbitPoint(x: 1724, y: 493, diameter: 234),
        OrbitPoint(x: 1304, y: 209, diameter: 152),
        OrbitPoint(x: 1370, y: 927, diameter: 205),
        OrbitPoint(x: 1002, y: 216, diameter: 150),
        OrbitPoint(x: 1060, y: 876, diameter: 166),
        OrbitPoint(x: 1576, y: 238, diameter: 105)
    ]

    static func at(_ slot: Int, map: Bool) -> Self {
        let point = positions[slot]
        guard map else { return point }
        switch slot {
        case 0: return .init(x: point.x, y: point.y, diameter: 356)
        case 2: return .init(x: 1304, y: 203, diameter: 138)
        case 3: return .init(x: 1392, y: 865, diameter: 174)
        case 4: return .init(x: 959, y: 270, diameter: 166)
        case 5: return .init(x: 1060, y: 829, diameter: 168)
        default: return .init(x: point.x, y: point.y, diameter: 176)
        }
    }
}

private struct TVOrbitPaths: View {
    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            for (a, b, angle, strength) in [(417.0, 295.0, -30.0, 0.44), (470, 348, 33, 0.3), (336, 437, 18, 0.2)] {
                let rect = CGRect(x: -a, y: -b, width: a * 2, height: b * 2)
                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: angle * .pi / 180)
                let ellipse = Path(ellipseIn: rect).applying(transform)
                let shine = Gradient(colors: [tvHomeIris.opacity(strength * 0.35), .white.opacity(strength),
                                              tvHomeIris.opacity(strength * 0.20), .white.opacity(strength * 0.88)])
                context.stroke(ellipse, with: .linearGradient(shine, startPoint: CGPoint(x: 300, y: 160),
                    endPoint: CGPoint(x: 945, y: 860)), lineWidth: 1.4)
                for turns in [0.12, 0.52, 0.87] {
                    let spot = CGPoint(x: a * cos(turns * .pi * 2), y: b * sin(turns * .pi * 2)).applying(transform)
                    let r = 2.6
                    context.fill(Path(ellipseIn: CGRect(x: spot.x - r, y: spot.y - r, width: 2 * r, height: 2 * r)),
                                 with: .color(.white.opacity(0.8)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct TVLensArt: View {
    @State private var framing: CGSize = .zero
    let url: URL?
    let fallback: String
    let isMap: Bool
    let active: Bool
    let focused: Bool
    let progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let rim = AngularGradient(colors: [.white.opacity(0.35), tvHomeIris.opacity(0.97),
                                          .white.opacity(0.25), .white.opacity(0.92),
                                          tvHomeIris.opacity(0.42), .white, .white.opacity(0.35)],
                                  center: .center, startAngle: .degrees(-52), endAngle: .degrees(308))
        ZStack {
            if isMap {
                Circle().fill(tvHomeIris.opacity(0.24)).offset(x: 42, y: -34)
                Circle().fill(VelvetColors.surfaceHighlight)
                    .overlay(Circle().strokeBorder(.white.opacity(0.46), lineWidth: 3))
                    .offset(x: 21, y: -17)
            }
            Circle()
                .fill(VelvetColors.surfaceHighlight)
                .overlay {
                    AsyncImage(url: url, transaction: Transaction(animation: reduceMotion ? nil : .easeIn(duration: 0.25))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill().offset(x: 480 * framing.width, y: 480 * framing.height)
                                .task(id: active ? url : nil) {
                                    guard active, let url else { return }
                                    try? await Task.sleep(for: .milliseconds(200))
                                    guard !Task.isCancelled else { return }
                                    // Render the same decoded image at thumbnail size. Do
                                    // not ask the image host for a second copy to crop it.
                                    let render = ImageRenderer(content: image.resizable().scaledToFit().frame(width: 512))
                                    render.scale = 1
                                    guard let frame = render.cgImage else { return }
                                    let offset = await ArtworkFraming.shared.offset(for: url, thumbnail: frame)
                                    guard !Task.isCancelled else { return }
                                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { framing = offset }
                                }
                        } else {
                            ZStack {
                                LinearGradient(colors: [tvHomeIris.opacity(0.48), VelvetColors.accentDeep.opacity(0.28), .black],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
                                if url == nil || phase.error != nil {
                                    Text(fallback).font(VelvetFont.display(50)).multilineTextAlignment(.center)
                                        .lineLimit(3).frame(width: 338)
                                }
                            }
                        }
                    }
                }
                .clipShape(Circle())
                .overlay {
                    Circle().fill(RadialGradient(stops: [
                        .init(color: .clear, location: 0.59),
                        .init(color: .black.opacity(0.14), location: 0.83),
                        .init(color: .black.opacity(0.54), location: 0.97),
                        .init(color: tvHomeIris.opacity(0.21), location: 1)
                    ], center: .center, startRadius: 0, endRadius: 240))
                    Circle().fill(LinearGradient(stops: [
                        .init(color: .white.opacity(0.32), location: 0),
                        .init(color: .white.opacity(0.02), location: 0.28),
                        .init(color: .clear, location: 0.43),
                        .init(color: tvHomeIris.opacity(0.17), location: 1)
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().strokeBorder(rim, lineWidth: active ? 3 : 5)
                    Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1.2).padding(8)
                    if let progress, !isMap {
                        Circle().trim(from: 0, to: min(max(progress, 0.002), 1))
                            .stroke(tvHomeIris, style: StrokeStyle(lineWidth: active ? 7 : 11, lineCap: .round))
                            .rotationEffect(.degrees(-90)).padding(active ? 9 : 13)
                    }
                }
                .shadow(color: .black.opacity(0.63), radius: 24, y: 15)
                .shadow(color: tvHomeIris.opacity(focused ? 0.42 : 0.07), radius: focused ? 48 : 18)
            if focused {
                Circle().strokeBorder(.white.opacity(0.95), lineWidth: 3).padding(-10)
                Circle().strokeBorder(tvHomeIris.opacity(0.28), lineWidth: 1.5).padding(-22)
                TVOrbitGlint()
            }
        }
        .frame(width: 480, height: 480)
    }
}

private struct TVOrbitGlint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moved = false
    var body: some View {
        ZStack {
            Circle().trim(from: 0.11, to: 0.22)
                .stroke(LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .blur(radius: 3).frame(width: 496, height: 496)
            Circle().fill(.white).frame(width: 6, height: 6)
                .shadow(color: tvHomeIris, radius: 8)
                .offset(y: -248)
        }
        .rotationEffect(.degrees(moved ? 61 : -40))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) { moved = true }
        }
    }
}
/// Hold the last decoded frame while the next request settles. The card's
/// identity and actions change immediately, even when artwork loads slowly.
private struct TVHomeBackdrop: View {
    let url: URL?
    let isMap: Bool
    @State private var previous: Image?
    @State private var settled: URL?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ink = VelvetColors.background
        ink.overlay {
            AsyncImage(url: settled, transaction: Transaction(animation: reduceMotion ? nil : .easeInOut(duration: 0.28))) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill().onAppear { previous = image }
                } else if let previous, phase.error == nil, settled != nil {
                    previous.resizable().scaledToFill()
                } else {
                    RadialGradient(colors: [VelvetColors.accentDeep.opacity(0.36), .clear],
                                   center: .topTrailing, startRadius: 0, endRadius: 1200)
                }
            }
        }.clipped()
        .saturation(isMap ? 0.54 : 0.88)
        .opacity(isMap ? 0.32 : 0.64)
        .overlay {
            LinearGradient(stops: [
                .init(color: ink.opacity(0.94), location: 0),
                .init(color: ink.opacity(0.76), location: 0.29),
                .init(color: ink.opacity(0.26), location: 0.54),
                .init(color: .clear, location: 0.81)
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [
                .init(color: ink.opacity(0.72), location: 0),
                .init(color: ink.opacity(0.06), location: 0.21),
                .init(color: .clear, location: 0.37),
                .init(color: ink.opacity(0.6), location: 0.57),
                .init(color: ink.opacity(0.65), location: 0.76),
                .init(color: ink, location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .overlay {
            RadialGradient(colors: [Color(hex: 0x8D75DD).opacity(0.28), .clear],
                           center: UnitPoint(x: 0.71, y: 0.5), startRadius: 40, endRadius: 690)
            Canvas { context, size in
                // Fixed seeds avoid twinkling every time progress is synced.
                var seed: UInt32 = 2_143
                func sample() -> CGFloat {
                    seed = 1_664_525 &* seed &+ 1_013_904_223
                    return CGFloat(seed) / CGFloat(UInt32.max)
                }
                for _ in 0..<210 {
                    let x = size.width * (0.4 + sample() * 0.6)
                    let y = size.height * sample()
                    let d = 0.8 + pow(sample(), 3) * 3.3
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                                 with: .color(.white.opacity(0.11 + sample() * 0.55)))
                }
            }
        }
        .task(id: url) {
            if settled != nil { try? await Task.sleep(for: .milliseconds(115)) }
            if !Task.isCancelled { settled = url }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
