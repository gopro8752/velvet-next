import SwiftUI
import SwiftData

/// Profile-scoped spatial discovery with a searchable full library.
struct HomeView: View {
    @EnvironmentObject private var container: AppContainer
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: HomeViewModel?

    /// The namespace whose rails are shown. The migrated "default" until a
    /// profile is selected. Drives the .id() below so the profile-scoped @Query
    /// rebuilds the instant the active profile changes.
    private var activeProfileId: String { settings.activeProfileId ?? ProfileStore.defaultId }

    var body: some View {
        ZStack {
            VelvetColors.background.ignoresSafeArea()
            if let viewModel {
                HomeContent(viewModel: viewModel, activeProfileId: activeProfileId)
                    // Rebuild the @Query (and its captured profile predicate) when
                    // the active profile changes — Continue Watching / My List then
                    // show only the new profile's rows.
                    .id(activeProfileId)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: MediaItem.self) { DetailsView(item: $0) }
        .navigationDestination(for: HomeDestination.self) { route in
            if let viewModel {
                HomeContent(viewModel: viewModel, activeProfileId: activeProfileId, route: route)
                    .id(activeProfileId)
            }
        }
        .task {
            if viewModel == nil {
                viewModel = HomeViewModel(
                    tmdb: container.tmdb,
                    settings: container.settings,
                    playback: container.playback,
                    companion: container.companion
                )
            }
        }
        // Spec §2 (reader side): the user is about to LOOK at Continue Watching —
        // pull the cursor-based delta now and tighten the cadence to 20s while
        // Home is the visible surface. No cursor reset, no full reconcile.
        .onAppear {
            container.sync.setHomeVisible(true)
            container.sync.pullNow()
            viewModel?.onHomeAppear()
        }
        .onDisappear { container.sync.setHomeVisible(false) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                container.sync.setHomeVisible(true)
                container.sync.pullNow()
                viewModel?.onHomeAppear()
            } else {
                container.sync.setHomeVisible(false)
            }
        }
        .onChange(of: activeProfileId) { _, _ in
            // Different profiles have their own discovery filtering and categories.
            viewModel?.refreshHiddenKeys()
            viewModel?.reloadProfileCategories()
        }
    }
}

private struct HomeContent: View {
    @ObservedObject var viewModel: HomeViewModel
    @EnvironmentObject private var settings: SettingsStore
    @EnvironmentObject private var profiles: ProfileStore

    private let route: HomeDestination?

    @Query private var progressRows: [WatchProgress]
    @Query private var myListRows: [MyListItem]

    init(viewModel: HomeViewModel, activeProfileId: String, route: HomeDestination? = nil) {
        self.viewModel = viewModel
        self.route = route
        // Profile-scoped, freshest first — only the active profile's rows.
        _progressRows = Query(
            filter: #Predicate<WatchProgress> { $0.profileId == activeProfileId },
            sort: \WatchProgress.updatedAt, order: .reverse)
        _myListRows = Query(
            filter: #Predicate<MyListItem> { $0.profileId == activeProfileId },
            sort: \MyListItem.addedAt, order: .reverse)
    }

    @State private var playTarget: PlayTarget?
    @State private var detailsItem: MediaItem?
    @State private var lens: HomeLens = .all
    @State private var query = ""
    @State private var removing: HomeCategory?
    @Environment(\.dismiss) private var dismiss
    @State private var categoryPrompt = ""
    @State private var showCategoryComposer = false
    @State private var playbackQueue: HomeCategory?
    @State private var queueLoading = false
    @State private var queueError: String?
    @State private var queueLoadTask: Task<Void, Never>?
    @EnvironmentObject private var container: AppContainer

    private var watching: [ContinueWatchingEntry] {
        progressRows.compactMap(ContinueWatchingEntry.init)
    }

    private var saved: [MediaItem] { myListRows.compactMap(HomeViewModel.mediaItem) }

    private var loading: Bool {
        viewModel.tmdbRows.contains { spec in
            if case .loading = viewModel.rowStates[spec.id] { return true }
            return false
        }
    }

    private func titles(_ id: String, matching type: MediaType? = nil) -> [MediaItem] {
        guard case .loaded(let items) = viewModel.rowStates[id] else { return [] }
        guard let type else { return items }
        return items.filter { $0.type == type }
    }

    /// Offer immediate resume, then a mix of collections. An in-progress
    /// episode always wins deduplication over the series in My List.
    private var sky: [OrbitPick] {
        let resumes = watching
        let library = saved
        let resumed = Dictionary(resumes.map { ($0.item.homeKey, $0) }, uniquingKeysWith: { first, _ in first })
        var output: [OrbitPick] = []
        var seen = Set<String>()
        func add(_ item: MediaItem, _ context: String, _ route: HomeDestination) {
            guard (lens.type == nil || item.type == lens.type), seen.insert(item.homeKey).inserted else { return }
            output.append(OrbitPick(item: item, resume: resumed[item.homeKey], context: context, route: route))
        }
        if lens == .saved {
            library.forEach { add($0, "My List", .saved(nil)) }
        } else {
            resumes.prefix(3).forEach { add($0.item, "Continue Watching", .watching(lens.type)) }
            let rows = viewModel.tmdbRows.compactMap { spec -> (RowSpec,[MediaItem])? in
                guard spec.id != "in_theaters", spec.id != "coming_soon" else { return nil }
                let items = titles(spec.id, matching: lens.type)
                return items.isEmpty ? nil : (spec,items)
            }
            // Deal one title per collection at a time. No giant first shelf.
            for pass in 0..<4 {
                if pass == 1 {
                    resumes.dropFirst(3).forEach { add($0.item, "Continue Watching", .watching(lens.type)) }
                    library.prefix(5).forEach { add($0, "My List", .saved(lens.type)) }
                }
                for (spec, items) in rows where items.indices.contains(pass) && output.count < 64 {
                    add(items[pass], spec.title, .collection(spec.id, lens.type))
                }
            }
        }
        return output
    }

    var body: some View {
        GeometryReader { window in
            if let route {
                destination(route, width: window.size.width)
                    .toolbar(.visible, for: .navigationBar)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                feed(width: window.size.width, height: window.size.height)
            }
        }
        .background(VelvetColors.background.ignoresSafeArea())
        .navigationDestination(item: $detailsItem) { item in
            DetailsView(item: item)
        }
        .sheet(isPresented: $showCategoryComposer) {
            categoryComposer
        }
        .overlay {
            if queueLoading {
                ZStack {
                    Color.black.opacity(0.65).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Preparing your playlist…")
                            .font(VelvetFont.body(15, .semibold))
                        Button("Cancel") {
                            queueLoadTask?.cancel()
                            queueLoadTask = nil
                            queueLoading = false
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(28)
                    .background(VelvetColors.surfaceElevated, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .alert("Couldn't start this category", isPresented: Binding(
            get: { queueError != nil }, set: { if !$0 { queueError = nil } }
        )) { Button("OK") { queueError = nil } } message: { Text(queueError ?? "") }
        .confirmationDialog("Remove this category?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible, presenting: removing) { category in
            Button("Remove category", role: .destructive) {
                viewModel.removeCategory(category.id)
                if case .category(let id, _) = route, id == category.id { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDisappear {
            queueLoadTask?.cancel()
            queueLoadTask = nil
            queueLoading = false
        }
        .playerPresenter(item: $playTarget, queue: $playbackQueue)
    }

    // MARK: Home

    @State private var showLibrary = false

    private func feed(width: CGFloat, height: CGFloat) -> some View {
        let items = sky
        return ZStack(alignment: .top) {
            if !items.isEmpty {
                VelvetSky(picks: items, list: Set(saved.map(\.homeKey)), play: { pick in
                    playbackQueue = nil
                    playTarget = pick.resume?.target ?? viewModel.playTarget(for: pick.item)
                }, save: viewModel.toggleMyList, details: { detailsItem = $0 }, browse: {
                    showLibrary = true
                }, refresh: { await viewModel.refresh() }, menu: { pick in
                    if let entry = pick.resume { continueWatchingMenu(for: entry) }
                    else { standardMenu(for: pick.item) }
                })
                .id(lens)
            } else {
                VStack {
                    Spacer()
                    if lens == .saved { emptyList }
                    else if loading { ProgressView().tint(HomeStyle.lilac).scaleEffect(1.25) }
                    else {
                        ContentUnavailableView {
                            Label(viewModel.allRowsFailed ? "Catalog unavailable" : "No picks here yet", systemImage: "sparkles")
                        } description: {
                            Text(viewModel.allRowsFailed ? "Check your server connection or try again." : "Explore a collection or switch filters.")
                        } actions: {
                            Button("Retry") { Task { await viewModel.refresh() } }.buttonStyle(.bordered)
                        }
                    }
                    Spacer()
                }.padding(.top, 92)
            }
            header(width: width).padding(.horizontal, HomeStyle.inset(width)).padding(.top, 4)
        }
        .frame(width: width, height: height)
        .navigationDestination(isPresented: $showLibrary) {
            HomeContent(viewModel: viewModel, activeProfileId: settings.activeProfileId ?? ProfileStore.defaultId, route: .library)
        }
    }

    private func header(width: CGFloat) -> some View {
        let singleLine = width >= 740
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("VELVET")
                    .font(VelvetFont.display(width >= 600 ? 22 : 18, .bold)).tracking(4.5)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 6)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if singleLine {
                    HomeLensPicker(selected: $lens)
                    Spacer(minLength: 0)
                }
                NavigationLink(value: HomeDestination.library) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.2x2")
                        if width >= 365 { Text("Library").font(VelvetFont.display(15, .semibold)) }
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 13).frame(height: 38)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.7))
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Browse collections")
                .accessibilityIdentifier("home.library")
                Button(action: createCategory) {
                    HomeGlassIcon(symbol: "plus", size: 38)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Make a category")
                .accessibilityIdentifier("home.create")
                Button { settings.profilePickerRequested = true } label: {
                    ProfileAvatar(profile: profiles.activeProfile, diameter: 36)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Switch profile")
            }
            .buttonStyle(.plain).foregroundStyle(.white)
            if !singleLine { HomeLensPicker(selected: $lens).frame(maxWidth: .infinity, alignment: width >= 600 ? .leading : .center) }
        }
    }

    private func poster(_ item: MediaItem, width: CGFloat, saved: Bool) -> some View {
        NavigationLink(value: item) { PosterCard(item: item, width: width) }
            .buttonStyle(.plain)
            .contextMenu {
                if saved { myListMenu(for: item) }
                else { standardMenu(for: item) }
            }
    }

    private func resumeButton(_ entry: ContinueWatchingEntry, width: CGFloat) -> some View {
        Button { playTarget = entry.target } label: {
            ContinueWatchingCard(item: entry.item, progressFraction: entry.progressFraction,
                                  progressLabel: entry.label, width: width)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Resume \(entry.item.title), \(entry.label)")
        .contextMenu { continueWatchingMenu(for: entry) }
    }

    // MARK: Collection pages

    @ViewBuilder
    private func destination(_ page: HomeDestination, width: CGFloat) -> some View {
        switch page {
        case .library:
            directory(width: width)
        case .watching(let type):
            let entries = watching.filter { type == nil || $0.item.type == type }
            ScrollView {
                if entries.isEmpty {
                    ContentUnavailableView("Nothing in progress", systemImage: "play.rectangle")
                } else {
                    HomeGrid(width: width, landscape: true) { cell in
                        ForEach(entries) { resumeButton($0, width: cell) }
                    }.padding(.vertical, 18)
                }
            }.navigationTitle("Continue Watching")
        case .saved(let type):
            let list = saved.filter { type == nil || $0.type == type }
            ScrollView {
                if list.isEmpty { emptyList }
                else { savedGrid(list, width: width).padding(.vertical, 18) }
            }.navigationTitle("My List")
        case .collection(let id, let type):
            let items = titles(id, matching: type)
            ScrollView {
                if items.isEmpty {
                    ContentUnavailableView("No titles here yet", systemImage: "film.stack")
                } else {
                    HomeGrid(width: width) { cell in
                        ForEach(items, id: \.homeKey) { poster($0, width: cell, saved: false) }
                    }.padding(.vertical, 18)
                }
            }.navigationTitle(viewModel.tmdbRows.first { $0.id == id }?.title ?? "Collection")
        case .category(let id, let type):
            if let original = viewModel.generatedCategories.first(where: { $0.id == id }),
               let category = filteredCategory(original, type: type) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(category.title)
                            .font(VelvetFont.display(28, .semibold))
                            .padding(.horizontal, HomeStyle.inset(width))
                        queueActions(category).padding(.horizontal, HomeStyle.inset(width))
                        HomeGrid(width: width, landscape: true) { cell in
                            ForEach(category.items) { categoryButton($0, in: category, width: cell) }
                        }
                    }.padding(.vertical, 18)
                }.navigationTitle("My Categories")
            } else {
                ContentUnavailableView("Category removed", systemImage: "rectangle.stack")
            }
        }
    }

    private func savedGrid(_ items: [MediaItem], width: CGFloat) -> some View {
        HomeGrid(width: width) { cell in
            ForEach(items, id: \.homeKey) { poster($0, width: cell, saved: true) }
        }
    }

    private var emptyList: some View {
        ContentUnavailableView("Your list is empty", systemImage: "bookmark",
                               description: Text("Tap the bookmark on a title to save it here."))
    }

    private func directory(width: CGFloat) -> some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let collections = viewModel.tmdbRows.filter {
            (term.isEmpty || $0.title.localizedCaseInsensitiveContains(term)) && !titles($0.id).isEmpty
        }
        let personal = viewModel.generatedCategories.filter { term.isEmpty || $0.title.localizedCaseInsensitiveContains(term) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if term.isEmpty {
                    libraryGroup("Library", width: width) {
                        let entries = watching
                        let list = saved
                        HomeLibraryLink(title: "Continue Watching", destination: .watching(nil),
                                        artwork: entries.first?.item.backdropUrl, count: entries.count, symbol: "play.fill")
                        HomeLibraryLink(title: "My List", destination: .saved(nil),
                                        artwork: list.first?.backdropUrl, count: list.count, symbol: "bookmark")
                    }
                    Button(action: createCategory) {
                        Label("Make a category", systemImage: "plus")
                            .font(VelvetFont.display(16)).foregroundStyle(HomeStyle.lilac)
                            .frame(minHeight: 44)
                    }.padding(.horizontal, HomeStyle.inset(width))
                }
                if !personal.isEmpty { personalDirectory(width: width, categories: personal) }
                if !collections.isEmpty {
                    libraryGroup("Discover", width: width) {
                        ForEach(collections) { spec in
                            let items = titles(spec.id)
                            HomeLibraryLink(title: spec.title, destination: .collection(spec.id, nil),
                                            artwork: items.first?.backdropUrl ?? items.first?.posterUrl, count: items.count)
                        }
                    }
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                else if !term.isEmpty && collections.isEmpty && personal.isEmpty {
                    ContentUnavailableView.search(text: term)
                }
            }
            .padding(.vertical, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Browse collections")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a collection")
        .refreshable { await viewModel.refresh() }
    }

    private func libraryGroup<Items: View>(_ title: String, width: CGFloat, @ViewBuilder items: () -> Items) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(VelvetFont.display(21))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(320, max(0, width - 76))), spacing: 36)],
                      spacing: 4, content: items)
        }
        .padding(.horizontal, HomeStyle.inset(width))
    }

    private func personalDirectory(width: CGFloat, categories: [HomeCategory]? = nil) -> some View {
        libraryGroup("My Categories", width: width) {
            ForEach(categories ?? viewModel.generatedCategories) { category in
                let first = category.items.first
                HomeLibraryLink(title: category.title, destination: .category(category.id, nil),
                                artwork: first?.stillUrl ?? first?.backdropUrl ?? first?.posterUrl, count: category.items.count)
                    .contextMenu {
                        Button("Play all", systemImage: "play.fill") { startCategory(category, shuffle: false) }
                        Button("Shuffle", systemImage: "shuffle") { startCategory(category, shuffle: true) }
                        removeButton(category)
                    }
            }
        }
    }

    // MARK: Personal categories

    private func createCategory() {
        viewModel.categoryError = nil
        showCategoryComposer = true
    }

    /// Pass exactly the visible entries to both Play all and Shuffle. The
    /// library always exposes the full category regardless of the Home lens.
    private func filteredCategory(_ category: HomeCategory, type: MediaType?) -> HomeCategory? {
        guard let type else { return category }
        var filtered = category
        filtered.items = category.items.filter { $0.type == type }
        return filtered.items.isEmpty ? nil : filtered
    }

    private func queueActions(_ category: HomeCategory) -> some View {
        HStack(spacing: 12) {
            Button { startCategory(category, shuffle: false) } label: {
                Label("Play all", systemImage: "play.fill")
                    .foregroundStyle(VelvetColors.background)
                    .padding(.horizontal, 16).frame(height: 42)
                    .background(HomeStyle.pearl, in: Capsule())
            }
            Button { startCategory(category, shuffle: true) } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .padding(.horizontal, 16).frame(height: 42)
                    .background(VelvetColors.surfaceElevated, in: Capsule())
            }
            Spacer(minLength: 0)
            Menu { removeButton(category) } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44).contentShape(Circle())
            }
            .accessibilityLabel("Category options")
        }
        .font(VelvetFont.display(15)).lineLimit(1).minimumScaleFactor(0.8)
        .buttonStyle(.plain)
    }

    private func removeButton(_ category: HomeCategory) -> some View {
        Button("Remove category", systemImage: "trash", role: .destructive) { removing = category }
    }

    private func categoryButton(_ entry: HomeCategoryItem, in category: HomeCategory, width: CGFloat) -> some View {
        Button { play(entry, in: category) } label: { CategoryTile(entry: entry, width: width) }
            .buttonStyle(.plain)
            .accessibilityLabel("Play \(entry.title)\(entry.episodeLabel.map { ", " + $0 } ?? "")")
            .contextMenu {
                Button("Play", systemImage: "play.fill") { play(entry, in: category) }
                Button(entry.type == .show ? "Go to show" : "Go to movie", systemImage: "info.circle") {
                    detailsItem = entry.item
                }
                myListToggleButton(for: entry.item)
                removeButton(category)
            }
    }

    private func play(_ entry: HomeCategoryItem, in category: HomeCategory) {
        guard viewModel.canPlayCategory(category) else { return }
        playbackQueue = nil
        playTarget = categoryTarget(entry)
    }

    private func startCategory(_ category: HomeCategory, shuffle: Bool) {
        guard !queueLoading, viewModel.canPlayCategory(category) else { return }
        let profile = settings.activeProfileId
        queueLoading = true
        queueLoadTask = Task { @MainActor in
            defer {
                if !Task.isCancelled { queueLoading = false; queueLoadTask = nil }
            }
            do {
                let queue = try await container.companion.categoryQueue(category, shuffle: shuffle)
                guard !Task.isCancelled, settings.activeProfileId == profile else { return }
                guard let first = queue.items.first else {
                    queueError = "There are no playable titles in this category."
                    return
                }
                playbackQueue = queue
                playTarget = first.target
            } catch {
                if !Task.isCancelled { queueError = error.localizedDescription }
            }
        }
    }

    private func categoryTarget(_ entry: HomeCategoryItem) -> PlayTarget {
        entry.season == nil ? viewModel.playTarget(for: entry.item) : entry.target
    }

    private var categoryComposer: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("What are you in the mood for?")
                    .font(VelvetFont.display(23, .semibold))
                Text("Try “Cartoon Network shows,” “Disney holiday episodes,” or “Star Wars movies in story order.” Years are optional. Type or use your keyboard’s microphone.")
                    .font(VelvetFont.body(15))
                    .foregroundStyle(VelvetColors.textSecondary)
                TextField("Describe your category", text: $categoryPrompt, axis: .vertical)
                    .lineLimit(3...5)
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(VelvetColors.cardPlaceholder, in: RoundedRectangle(cornerRadius: 12))
                    .disabled(viewModel.isGeneratingCategory)
                if let error = viewModel.categoryError {
                    Text(error).font(VelvetFont.body(14)).foregroundStyle(.orange)
                }
                if viewModel.isGeneratingCategory {
                    HStack { ProgressView(); Text("Building your category…") }
                } else {
                    Button("Create category") { viewModel.createCategory(prompt: categoryPrompt) }
                        .buttonStyle(.borderedProminent)
                        .disabled(categoryPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || categoryPrompt.count > 500)
                }
                Spacer()
            }
            .padding(24)
            .background(VelvetColors.background)
            .navigationTitle("Make a category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showCategoryComposer = false } } }
            .onChange(of: viewModel.isGeneratingCategory) { wasGenerating, isGenerating in
                if wasGenerating && !isGenerating && viewModel.categoryError == nil {
                    if route == nil { lens = .all }
                    categoryPrompt = ""
                    showCategoryComposer = false
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Context menus — exact Android long-press action sets

    /// CW show: Resume / Start episode over / Go to show / Remove from Continue
    /// Watching / Clear watch progress / My List toggle. Movie variant drops Clear
    /// and says "Start over" / "Go to movie".
    @ViewBuilder
    private func continueWatchingMenu(for entry: ContinueWatchingEntry) -> some View {
        let item = entry.item
        let isShow = item.type == .show
        Button {
            playTarget = entry.target
        } label: {
            Label("Resume", systemImage: "play.fill")
        }
        Button {
            playTarget = viewModel.startOver(entry)
        } label: {
            Label(isShow ? "Start episode over" : "Start over",
                  systemImage: "arrow.counterclockwise")
        }
        Button {
            detailsItem = item
        } label: {
            Label(isShow ? "Go to show" : "Go to movie", systemImage: "info.circle")
        }
        Button(role: .destructive) {
            viewModel.removeFromContinueWatching(item)
        } label: {
            Label("Remove from Continue Watching", systemImage: "xmark.circle")
        }
        if isShow {
            Button(role: .destructive) {
                viewModel.clearAllProgress(item)
            } label: {
                Label("Clear watch progress", systemImage: "trash")
            }
        }
        myListToggleButton(for: item)
    }

    /// My List rail: Go to details / Play / Remove from My List (destructive).
    @ViewBuilder
    private func myListMenu(for item: MediaItem) -> some View {
        goToDetailsButton(for: item)
        playButton(for: item)
        Button(role: .destructive) {
            viewModel.removeFromMyList(item)
        } label: {
            Label("Remove from My List", systemImage: "trash")
        }
    }

    /// Ordinary row cards: Go to details / Play / My List toggle.
    @ViewBuilder
    private func standardMenu(for item: MediaItem) -> some View {
        goToDetailsButton(for: item)
        playButton(for: item)
        myListToggleButton(for: item)
    }

    private func goToDetailsButton(for item: MediaItem) -> some View {
        Button {
            detailsItem = item
        } label: {
            Label("Go to details", systemImage: "info.circle")
        }
    }

    /// Plain target: shows resolve to the next unwatched episode downstream.
    private func playButton(for item: MediaItem) -> some View {
        Button {
            playTarget = PlayTarget(mediaId: item.id, type: item.type, season: nil, episode: nil)
        } label: {
            Label("Play", systemImage: "play.fill")
        }
    }

    /// Membership is resolved when the menu opens, so the label is final — no flicker.
    @ViewBuilder
    private func myListToggleButton(for item: MediaItem) -> some View {
        if viewModel.isInMyList(item) {
            Button {
                viewModel.toggleMyList(item)
            } label: {
                Label("Remove from My List", systemImage: "minus")
            }
        } else {
            Button {
                viewModel.toggleMyList(item)
            } label: {
                Label("Add to My List", systemImage: "plus")
            }
        }
    }
}
