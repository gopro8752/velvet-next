import SwiftUI
import ImageIO

struct HomeGlassIcon: View {
    let symbol: String
    var size: CGFloat = 48
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.23), lineWidth: 0.7))
    }
}

struct OrbitPick: Identifiable {
    let item: MediaItem
    let resume: ContinueWatchingEntry?
    let context: String
    let route: HomeDestination
    var id: String { item.homeKey }
}

/// Decode directly to display-sized thumbnails away from the main actor.
/// Avoid allocating a full backdrop for each satellite as it moves.
private actor OrbitArtwork {
    static let shared = OrbitArtwork()
    private let cache = NSCache<NSString, UIImage>()
    private var requests: [String: Task<UIImage?, Never>] = [:]

    init() {
        cache.totalCostLimit = 42 * 1024 * 1024
        cache.countLimit = 70
    }

    func image(_ url: URL, pixels: Int) async -> UIImage? {
        let key = "\(pixels):\(url.absoluteString)"
        if let cached = cache.object(forKey: key as NSString) { return cached }
        if let active = requests[key] { return await active.value }
        while requests.count >= 12 {
            guard !Task.isCancelled else { return nil }
            try? await Task.sleep(for: .milliseconds(80))
            if let active = requests[key] { return await active.value }
            if let cached = cache.object(forKey: key as NSString) { return cached }
        }
        guard !Task.isCancelled else { return nil }
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }
        requests[key] = task
        let value = await task.value
        requests[key] = nil
        if let value, let cg = value.cgImage {
            cache.setObject(value, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        }
        return value
    }
}

private struct OrbImage: View {
    let url: URL?
    let pixels: Int
    var diameter: CGFloat = 0
    @State private var framing: CGSize = .zero
    @State private var art: UIImage?
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        ZStack {
            if let art {
                Image(uiImage: art).resizable().scaledToFill()
                    .offset(x: diameter * framing.width, y: diameter * framing.height)
                    .transition(.opacity)
            }
        }
        .task(id: "\(pixels):\(url?.absoluteString ?? "")") {
            guard let url else { art = nil; return }
            let new = await OrbitArtwork.shared.image(url, pixels: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeOut(duration: 0.24)) {
                art = new
                framing = .zero
            }
            guard diameter > 0, let new else { return }
            // Let fast swipes settle before doing any subject detection.
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled,
                  let frame = await new.byPreparingThumbnail(ofSize: CGSize(width: 512, height: 512))?.cgImage,
                  !Task.isCancelled else { return }
            let crop = await ArtworkFraming.shared.offset(for: url, thumbnail: frame)
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: 0.32)) { framing = crop }
        }
    }
}

private struct OrbitalSky: View {
    let radius: CGFloat
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width/2, y: size.height/2)
            let frost = Color(red: 0.80, green: 0.84, blue: 1)
            // A stable field. No timers, simulated stars or gradients on the UI thread.
            for i in 1...148 {
                let x = CGFloat((i * 1477) % 997) / 997 - 0.5
                let y = CGFloat((i * i * 61) % 991) / 991 - 0.5
                let p = CGRect(x: x * size.width, y: y * size.height,
                               width: i % 19 == 0 ? 2 : 0.9, height: i % 19 == 0 ? 2 : 0.9)
                context.fill(Path(ellipseIn: p), with: .color(frost.opacity(Double(i % 6) * 0.087)))
            }
            for i in 0..<3 {
                var ring = context
                ring.rotate(by: .degrees([-32.0, 23, 68][i]))
                let box = CGRect(x: -radius, y: -radius, width: radius*2, height: radius*2)
                let path = Path(ellipseIn: box.insetBy(dx: -CGFloat(i)*8, dy: CGFloat(i)*19))
                ring.stroke(path, with: .linearGradient(Gradient(colors: [frost.opacity(0.04), frost.opacity(0.44), .clear]),
                        startPoint: CGPoint(x: -radius, y: radius), endPoint: CGPoint(x: radius, y: -radius)), lineWidth: 0.65)
                ring.stroke(path, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, dash: [0.3, radius * 0.51]))
            }
        }.allowsHitTesting(false)
    }
}

private struct GlassPlanet: View {
    let pick: OrbitPick
    let diameter: CGFloat
    let selected: Bool
    var body: some View {
        let item = pick.item
        let art = item.backdropUrl ?? item.posterUrl
        Circle()
            .fill(LinearGradient(colors: [Color(hex: 0x534774), Color(hex: 0x161426)], startPoint: .top, endPoint: .bottom))
            .overlay {
                Text(item.title).font(VelvetFont.display(selected ? 19 : 11, .semibold))
                    .multilineTextAlignment(.center).minimumScaleFactor(0.6).lineLimit(3).padding(5)
            }
            .overlay { OrbImage(url: art, pixels: selected ? 960 : 320, diameter: selected ? diameter : 0) }
            .overlay {
                RadialGradient(stops: [.init(color: .clear, location: 0.62),
                                       .init(color: .black.opacity(0.46), location: 0.96),
                                       .init(color: .white.opacity(0.32), location: 1)],
                               center: .center, startRadius: 0, endRadius: diameter/2)
            }
            .overlay {
                LinearGradient(stops: [.init(color: .white.opacity(0.36), location: 0),
                                       .init(color: .clear, location: 0.32),
                                       .init(color: .clear, location: 0.77),
                                       .init(color: .indigo.opacity(0.25), location: 1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(AngularGradient(colors: [.white.opacity(0.24), .cyan.opacity(0.32), .white,
                    .clear, .white, .white.opacity(0.24)], center: .center), lineWidth: selected ? 2.0 : 1.1)
                if selected {
                    Circle().stroke(.white.opacity(0.33), lineWidth: 0.6).padding(-4)
                    Circle().trim(from: 0.48, to: 0.78)
                        .stroke(.linearGradient(colors: [.clear, .white, .clear], startPoint: .bottomLeading, endPoint: .topTrailing), lineWidth: 1.5)
                        .padding(-4).shadow(color: .cyan, radius: 5)
                }
                if let progress = pick.resume?.progressFraction, progress > 0 {
                    Circle().trim(from: 0, to: progress).stroke(HomeStyle.lilac,
                        style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)).padding(-3)
                }
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: selected ? Color(hex: 0xA88BFF).opacity(0.40) : .black.opacity(0.55),
                    radius: selected ? 19 : 8, y: selected ? 0 : 6)
            .contentShape(Circle())
    }
}

/// A thumb can drag from the center onto a neighbor, tap a planet, or swipe
/// through the mix. The centered choice is always the one Play will open.
struct VelvetSky<Menu: View>: View {
    let picks: [OrbitPick]
    let list: Set<String>
    let play: (OrbitPick) -> Void
    let save: (MediaItem) -> Void
    let details: (MediaItem) -> Void
    let browse: () -> Void
    let refresh: () async -> Void
    @ViewBuilder let menu: (OrbitPick) -> Menu
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject private var container: AppContainer
    @State private var selection: String?
    @State private var extra: MediaDetails?
    @State private var nearby = false
    @GestureState private var drag: CGSize = .zero

    private var chosen: OrbitPick { picks.first { $0.id == selection } ?? picks[0] }
    private var movie: MediaItem {
        guard let extra, extra.item.homeKey == chosen.id else { return chosen.item }
        return extra.item
    }
    private var unavailable: Bool { extra?.item.homeKey == chosen.id && extra?.digitallyAvailable == false }
    private var animation: Animation? { reduced ? nil : .spring(response: 0.5, dampingFraction: 0.82) }

    private var visible: [OrbitPick] {
        let index = picks.firstIndex { $0.id == selection } ?? 0
        let following = Array(picks.dropFirst(index + 1)) + Array(picks.prefix(index))
        guard nearby else {
            if following.count <= 6 { return [chosen] + following }
            return [chosen] + Array(following.prefix(5)) + Array(following.suffix(1))
        }
        let current = chosen
        let anchor = movie
        let genres = Set(anchor.genres)
        // Stable ties preserve personal and collection order.
        let scored = following.map { candidate in
            let score = genres.intersection(candidate.item.genres).count * 4
                + (candidate.context == current.context ? 2 : 0) + (candidate.item.type == anchor.type ? 1 : 0)
            return (score, candidate)
        }
        return [chosen] + scored.sorted { $0.0 > $1.0 }.prefix(6).map(\.1)
    }

    private func advance(_ by: Int) {
        guard let index = picks.firstIndex(where: { $0.id == chosen.id }) else { return }
        select(picks[(index + by + picks.count) % picks.count])
    }
    private func select(_ next: OrbitPick) {
        withAnimation(animation) { selection = next.id }
    }

    var body: some View {
        GeometryReader { canvas in
            let size = canvas.size
            let wide = size.width > size.height * 1.08
            let header: CGFloat = size.width >= 740 ? 56 : 106
            let space = max(160, size.height - header)
            ZStack {
                sky(size)
                if wide {
                    HStack(spacing: 0) {
                        readout(wide: true, compact: space < 330).frame(width: size.width * 0.44)
                        planets
                    }.padding(.top, header)
                } else {
                    VStack(spacing: 0) {
                        planets
                        readout(wide: false, compact: space < 485)
                            .frame(height: min(space * 0.43, space < 485 ? 170 : 213))
                    }.padding(.top, header)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .sensoryFeedback(.selection, trigger: chosen.id)
        .onChange(of: picks.map(\.id), initial: true) { _, keys in
            if !keys.contains(selection ?? "") { selection = keys.first }
        }
        .task(id: chosen.id) {
            let pick = chosen
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            let data = try? await container.tmdb.details(id: pick.item.id, type: pick.item.type)
            guard !Task.isCancelled else { return }
            withAnimation(reduced ? nil : .easeInOut(duration: 0.28)) { extra = data }
        }
    }

    private func sky(_ size: CGSize) -> some View {
        ZStack {
            Color(hex: 0x090A17)
            Color.clear.overlay {
                OrbImage(url: movie.backdropUrl ?? chosen.item.backdropUrl ?? movie.posterUrl, pixels: 1024)
                    .id(chosen.id).transition(.opacity)
            }.clipped().blur(radius: 23, opaque: true).opacity(0.61)
            LinearGradient(stops: [.init(color: Color(hex: 0x050512).opacity(0.69), location: 0),
                                   .init(color: Color(hex: 0x0B0924).opacity(0.25), location: 0.30),
                                   .init(color: Color(hex: 0x08081A).opacity(0.72), location: 0.61),
                                   .init(color: Color(hex: 0x070711), location: 0.97)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(hex: 0x50BFE7).opacity(0.18), .clear],
                           center: UnitPoint(x: 0.89, y: 0.23), startRadius: 5, endRadius: size.width * 0.68)
            RadialGradient(colors: [Color(hex: 0x8964FF).opacity(0.34), .clear],
                           center: UnitPoint(x: 0.47, y: 0.45), startRadius: 10, endRadius: size.width * 0.58)
        }.ignoresSafeArea().allowsHitTesting(false)
    }

    private func position(_ slot: Int, _ r: CGFloat) -> CGSize {
        guard slot > 0 else { return .zero }
        let angle = CGFloat([-109, -47, 12, 71, 134, 192][slot-1]) * .pi / 180
        return CGSize(width: cos(angle)*r, height: sin(angle)*r)
    }

    private var planets: some View {
        GeometryReader { field in
            let side = min(field.size.width, field.size.height)
            let r = side * 0.365
            let shown = visible
            let center = CGPoint(x: field.size.width/2, y: field.size.height/2)
            ZStack {
                OrbitalSky(radius: r)
                ForEach(shown, id: \.id) { pick in
                    let i = shown.firstIndex(where: { $0.id == pick.id }) ?? 0
                    let offset = position(i, r)
                    let d = i == 0 ? side * 0.456 : max(42, side * (i.isMultiple(of: 2) ? 0.165 : 0.207))
                    Button {
                        if i == 0 { open(pick) } else { select(pick) }
                    } label: {
                        GlassPlanet(pick: pick, diameter: d, selected: i == 0)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { menu(pick) }
                    .accessibilityLabel(i == 0 ? primaryLabel + " " + movie.title : "Select " + pick.item.title)
                    .accessibilityIdentifier(i == 0 ? "home.center" : "home.neighbor.\(i)")
                    .position(x: center.x + offset.width, y: center.y + offset.height)
                    .offset(x: reduced ? 0 : drag.width * 0.12, y: reduced ? 0 : drag.height * 0.12)
                    .zIndex(i == 0 ? 2 : 1)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 18)
                .updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    let dx = value.translation.width, dy = value.translation.height
                    if hypot(value.startLocation.x-center.x, value.startLocation.y-center.y) < r * 0.65,
                       hypot(dx, dy) > r * 0.6, shown.count > 1 {
                        let nearest = (1..<shown.count).min { a,b in
                            let p = position(a, r), q = position(b, r)
                            return hypot(dx-p.width, dy-p.height) < hypot(dx-q.width, dy-q.height)
                        }
                        if let nearest { select(shown[nearest]) }
                    } else if abs(dx) > 28 { advance(dx < 0 ? 1 : -1) }
                    else if dy < -50 { browse() }
                    else if dy > 85 { Task { await refresh() } }
                })
            .simultaneousGesture(MagnifyGesture().onEnded { value in
                if value.magnification < 0.78 { browse() }
                else if value.magnification > 1.28 { details(movie) }
            })
            .accessibilityAction(named: "Next title") { advance(1) }
            .accessibilityAction(named: "Previous title") { advance(-1) }
        }
    }

    private var primaryLabel: String {
        unavailable ? "Details" : (chosen.resume == nil ? "Play" : "Resume")
    }

    private func open(_ pick: OrbitPick) {
        if unavailable { details(movie) } else { play(pick) }
    }

    private func readout(wide: Bool, compact: Bool) -> some View {
        VStack(alignment: wide ? .leading : .center, spacing: compact ? 7 : 12) {
            NavigationLink(value: nearby ? HomeDestination.library : chosen.route) {
                HStack(spacing: 4) {
                    Text(nearby ? "More like this" : chosen.context).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                }.font(VelvetFont.display(14, .semibold)).foregroundStyle(Color(hex: 0xD3CAFF))
            }.buttonStyle(.plain).accessibilityIdentifier("home.collection")
            Button { details(movie) } label: {
                Text(movie.title).font(VelvetFont.display(compact ? 26 : (wide ? 43 : 34), .bold))
                    .tracking(-0.9).multilineTextAlignment(wide ? .leading : .center)
                    .lineLimit(2).minimumScaleFactor(0.68).foregroundStyle(.white)
                    .contentTransition(.opacity)
            }.buttonStyle(.plain).accessibilityIdentifier("home.feature.title")
            Text(metadata).font(VelvetFont.body(compact ? 12 : 14, .medium))
                .lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(.white.opacity(0.78))
            if wide && !compact, let summary = movie.overview {
                Text(summary).font(VelvetFont.body(16)).lineLimit(3)
                    .foregroundStyle(.white.opacity(0.8))
            }
            HStack(spacing: compact ? 8 : 13) {
                Button { withAnimation(animation) { nearby.toggle() } } label: {
                    HomeGlassIcon(symbol: nearby ? "sparkles" : "wand.and.stars", size: 44)
                        .background(nearby ? Color.indigo : .clear, in: Circle())
                }.accessibilityLabel("More like this").accessibilityIdentifier("home.related").accessibilityAddTraits(nearby ? .isSelected : [])
                Button { open(chosen) } label: {
                    Label(primaryLabel, systemImage: unavailable ? "info.circle" : "play.fill")
                        .font(VelvetFont.display(17, .bold)).foregroundStyle(Color(hex: 0x100D1D))
                        .frame(minWidth: compact ? 112 : 140, minHeight: compact ? 46 : 52)
                        .background(HomeStyle.pearl, in: Capsule())
                        .shadow(color: .purple.opacity(0.24), radius: 16)
                }.accessibilityIdentifier("home.play")
                Button { save(movie) } label: {
                    HomeGlassIcon(symbol: list.contains(chosen.id) ? "bookmark.fill" : "bookmark", size: 44)
                }.accessibilityLabel(list.contains(chosen.id) ? "Remove from My List" : "Add to My List")
                Button { details(movie) } label: { HomeGlassIcon(symbol: "info", size: 44) }
                    .accessibilityLabel("Details")
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, compact ? 10 : 20)
        .padding(.bottom, compact ? 4 : 12)
        .frame(maxWidth: .infinity, alignment: wide ? .leading : .center)
    }

    private var metadata: String {
        if let resume = chosen.resume { return resume.label }
        var parts = [movie.type == .show ? "Series" : "Movie"]
        if let year = movie.year { parts.append(year) }
        if let genre = movie.genres.first { parts.append(genre) }
        if let duration = movie.runtimeMinutes, duration > 0 {
            parts.append(duration < 60 ? "\(duration)m" : "\(duration/60)h \(duration%60)m")
        }
        return parts.joined(separator: "   ·   ")
    }
}
