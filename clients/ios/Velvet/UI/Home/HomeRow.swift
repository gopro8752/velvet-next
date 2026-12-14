import SwiftUI

enum HomeStyle {
    static let pearl = Color(hex: 0xF1EEFF)
    static let lilac = Color(hex: 0xBBACFF)
    static func inset(_ width: CGFloat) -> CGFloat { width >= 600 ? 36 : 18 }
}

extension MediaItem {
    // TMDB IDs are only unique within a single media type.
    var homeKey: String { "\(type.rawValue):\(id)" }
}

enum HomeLens: String, CaseIterable, Identifiable {
    case all = "All", movies = "Movies", series = "Series", saved = "My List"
    var id: String { rawValue }
    var type: MediaType? {
        switch self {
        case .movies: .movie
        case .series: .show
        default: nil
        }
    }
}

enum HomeDestination: Hashable {
    case library
    case watching(MediaType?)
    case saved(MediaType?)
    case category(String, MediaType?)
    case collection(String, MediaType?)
}

struct HomeLensPicker: View {
    @Binding var selected: HomeLens
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HomeLens.allCases) { lens in
                let active = lens == selected
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) { selected = lens }
                } label: {
                    Text(lens.rawValue)
                        .font(VelvetFont.display(15, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(active ? VelvetColors.background : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if active {
                                Capsule().fill(HomeStyle.pearl).matchedGeometryEffect(id: "lens", in: selection)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .accessibilityIdentifier("home.filter." + lens.rawValue)
            }
        }
        .padding(3)
        .frame(maxWidth: 390)
        .background(.ultraThinMaterial, in: Capsule())
        .background(.black.opacity(0.22), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Headers double as links into a full adaptive grid. Rail previews never
/// determine which titles are available from the collection itself.
struct HomeGrid<Content: View>: View {
    let width: CGFloat
    var landscape = false
    @ViewBuilder let content: (CGFloat) -> Content
    var body: some View {
        let inset = HomeStyle.inset(width)
        let space = max(0, width - 2 * inset)
        let count = landscape ? max(space < 295 ? 1 : 2, Int((space + 12) / 220))
                              : max(space < 280 ? 2 : 3, Int((space + 12) / 152))
        let cell = max(0, (space - 12 * CGFloat(count - 1)) / CGFloat(count))
        let columns = Array(repeating: GridItem(.fixed(cell), spacing: 12, alignment: .top), count: count)
        LazyVGrid(columns: columns, spacing: 22) { content(cell) }
            .padding(.horizontal, inset)
    }
}

struct CategoryTile: View {
    let entry: HomeCategoryItem
    let width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardArtwork(url: entry.stillUrl ?? entry.backdropUrl ?? entry.posterUrl)
                .frame(width: width, height: width * 9 / 16).clipped()
                .overlay(alignment: .bottomLeading) {
                    Image(systemName: "play.circle.fill").font(.system(size: 25))
                        .foregroundStyle(.white).shadow(radius: 4).padding(9)
                }
                .clipShape(RoundedRectangle(cornerRadius: 13))
            CardCaption(item: entry.item, width: width)
            if let episode = entry.episodeLabel {
                Text(episode).font(VelvetFont.body(12)).lineLimit(2)
                    .foregroundStyle(VelvetColors.textSecondary)
                    .frame(width: width, alignment: .leading).padding(.top, 3)
            }
        }
    }
}

struct HomeLibraryLink: View {
    let title: String
    let destination: HomeDestination
    let artwork: URL?
    let count: Int
    var symbol: String = "rectangle.stack"
    var body: some View {
        NavigationLink(value: destination) {
            HStack(spacing: 14) {
                ZStack {
                    VelvetColors.surfaceHighlight
                    if let artwork { CardArtwork(url: artwork) }
                    else { Image(systemName: symbol).foregroundStyle(HomeStyle.lilac) }
                }
                .frame(width: 78, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(title).font(VelvetFont.display(17, .medium)).lineLimit(2)
                    .multilineTextAlignment(.leading).foregroundStyle(VelvetColors.textPrimary)
                Spacer(minLength: 5)
                Text("\(count)").font(VelvetFont.body(13)).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(VelvetColors.textSecondary)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
