import AidokuRunner
import CoreData
import SwiftUI

struct ForYouView: View {
    struct Pick: Decodable, Identifiable, Equatable {
        let id: Int
        let title: String
        let cover: String
    }
    struct Shelf: Decodable {
        let name: String
        let items: [Pick]
    }
    private struct Response: Decodable { let shelves: [Shelf] }

    let onSelect: (String) -> Void

    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var failed = false
    @State private var showAccount = false
    @State private var preview: Pick?

    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let ticker = Timer.publish(every: 6, on: .main, in: .common).autoconnect()
    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)

    private var background: Color {
        colorScheme == .dark ? Color(red: 0.05, green: 0.08, blue: 0.18) : Color(.systemBackground)
    }

    private var placeholderFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.secondary.opacity(0.14)
    }

    private var visible: [Shelf] { shelves.filter { !$0.items.isEmpty } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if failed {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("Couldn’t load your picks.")
                            .font(.headline)
                        Button("Retry") { Task { await load() } }
                            .buttonStyle(.borderedProminent)
                            .tint(gold)
                            .foregroundColor(.black)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(32)
                }
                if loading && shelves.isEmpty { skeleton }
                if let top = visible.first {
                    billboard(Array(top.items.prefix(5)))
                }
                ForEach(Array(visible.enumerated()), id: \.element.name) { index, shelf in
                    row(shelf, ranked: index == 0)
                }
            }
            .padding(.bottom, 28)
            .frame(maxWidth: 1120)
            .frame(maxWidth: .infinity)
        }
        .background(background.ignoresSafeArea())
        .foregroundColor(.primary)
        .accentColor(gold)
        .refreshable { await load() }
        .navigationTitle("For You")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                NavigationLink(destination: RecomExploreView(onSelect: onSelect)) {
                    Image(systemName: "magnifyingglass")
                }
                NavigationLink(destination: CloudLibraryView(onSelect: onSelect)) {
                    Image(systemName: "icloud")
                }
                Button { showAccount = true } label: {
                    Image(systemName: "person.crop.circle")
                }
            }
        }
        .sheet(isPresented: $showAccount, onDismiss: { Task { await load() } }) { RecomAccountView() }
        .sheet(item: $preview) { sheet($0) }
        .onAppear {
            if !UserDefaults.standard.bool(forKey: "recom.welcomed") {
                UserDefaults.standard.set(true, forKey: "recom.welcomed")
                showAccount = true
            }
        }
        .task { if shelves.isEmpty { await load() } }
    }

    private func billboard(_ picks: [Pick]) -> some View {
        let isWide = sizeClass == .regular
        return VStack(spacing: 12) {
            TabView(selection: $page) {
                ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                    Button { select(pick) } label: {
                        if isWide {
                            tabletHeroCard(pick)
                        } else {
                            mobileHeroCard(pick, isActive: page == index)
                        }
                    }
                    .buttonStyle(PressStyle())
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: isWide ? 360 : min(UIScreen.main.bounds.height * 0.62, 560))
            HStack(spacing: 6) {
                ForEach(picks.indices, id: \.self) { index in
                    Capsule().fill(gold.opacity(index == page ? 1 : 0.35))
                        .frame(width: index == page ? 20 : 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(), value: page)
        }
        .onReceive(ticker) { _ in
            guard !reduceMotion, preview == nil, !showAccount, picks.count > 1 else { return }
            withAnimation(.easeInOut(duration: 0.7)) { page = (page + 1) % picks.count }
        }
    }

    private func mobileHeroCard(_ pick: Pick, isActive: Bool) -> some View {
        cover(pick)
            .scaleEffect(isActive && !reduceMotion ? 1.06 : 1)
            .animation(.linear(duration: 6.5), value: page)
            .clipped()
            .overlay(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.42),
                        .init(color: background.opacity(0.75), location: 0.78),
                        .init(color: background, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                VStack(alignment: .leading, spacing: 6) {
                    Text("Top pick for you")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(gold)
                    Text(pick.title)
                        .font(.title.bold())
                        .foregroundColor(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(20),
                alignment: .bottomLeading
            )
    }

    private func tabletHeroCard(_ pick: Pick) -> some View {
        HStack(spacing: 28) {
            cover(pick)
                .frame(width: 210, height: 315)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
            VStack(alignment: .leading, spacing: 12) {
                Text("TOP PICK FOR YOU")
                    .font(.caption.weight(.bold))
                    .foregroundColor(gold)
                Text(pick.title)
                    .font(.largeTitle.bold())
                    .foregroundColor(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 10) {
                    Label("Explore title", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(gold)
                        .foregroundColor(.black)
                        .clipShape(Capsule())
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            cover(pick)
                .blur(radius: 38)
                .opacity(colorScheme == .dark ? 0.3 : 0.16)
                .overlay(
                    LinearGradient(
                        colors: [background.opacity(0.2), background],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private func row(_ shelf: Shelf, ranked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.name)
                .font(.title3.weight(.semibold))
                .foregroundColor(.primary)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 13) {
                    ForEach(Array(shelf.items.prefix(ranked ? 10 : shelf.items.count).enumerated()), id: \.element.id) { index, pick in
                        HStack(alignment: .bottom, spacing: 2) {
                            if ranked {
                                Text("\(index + 1)")
                                    .font(.system(size: 76, weight: .black))
                                    .foregroundColor(gold)
                            }
                            card(pick)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .padding(.top, 24)
    }

    private var skeleton: some View {
        VStack(spacing: 24) {
            RoundedRectangle(cornerRadius: 24)
                .fill(placeholderFill)
                .frame(height: sizeClass == .regular ? 340 : 420)
            HStack(spacing: 13) {
                ForEach(0..<3, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14)
                        .fill(placeholderFill)
                        .aspectRatio(2 / 3, contentMode: .fit)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .shimmering()
    }

    private func card(_ pick: Pick) -> some View {
        Button { select(pick) } label: {
            VStack(alignment: .leading, spacing: 8) {
                cover(pick)
                    .frame(width: 118, height: 177)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                Text(pick.title + "\n")
                    .font(.caption)
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: 118)
        }
        .buttonStyle(PressStyle())
    }

    private func cover(_ pick: Pick) -> some View {
        placeholderFill
            .overlay(
                AsyncImage(url: URL(string: pick.cover)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.clear
                }
            )
            .clipped()
            .contentShape(Rectangle())
    }

    private func select(_ pick: Pick) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        preview = pick
    }

    private func sheet(_ pick: Pick) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                HStack(alignment: .top, spacing: 16) {
                    cover(pick)
                        .frame(width: 112, height: 168)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(pick.title)
                            .font(.title2.bold())
                            .foregroundColor(.primary)
                        Text("Recommended for you")
                            .font(.caption.weight(.medium))
                            .foregroundColor(gold)
                    }
                    Spacer(minLength: 0)
                }
                Button {
                    preview = nil
                    onSelect(pick.title)
                } label: {
                    Label("Find on my sources", systemImage: "magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(gold)
                .foregroundColor(.black)
                RecomRatingView(title: pick.title)
                Button("Close") { preview = nil }
                    .foregroundColor(.secondary)
            }
            .padding(20)
        }
        .background(background.ignoresSafeArea())
    }

    private struct PressStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
        }
    }

    @MainActor
    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        let library = CoreDataManager.shared.getLibraryManga().compactMap { $0.manga?.toNewManga() }
        let owned = Set(library.map { $0.title.lowercased() })
        do {
            var request = URLRequest(url: URL(string: "https://getrecom.vercel.app/api/for-you")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let cookie = await RecomAccount.cookie() {
                request.setValue(cookie, forHTTPHeaderField: "Cookie")
            }
            let body: [String: Any] = ["ids": [Int](), "genres": library.flatMap { $0.tags ?? [] }]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            shelves = try JSONDecoder().decode(Response.self, from: data).shelves.map { shelf in
                Shelf(name: shelf.name, items: shelf.items.filter { !owned.contains($0.title.lowercased()) })
            }
        } catch {
            failed = true
        }
    }
}

struct CloudLibraryView: View {
    let onSelect: (String) -> Void
    @State private var titles: [CloudTitle] = []
    @State private var message = "Loading…"
    @State private var importStatus = "Sync cloud library to app"
    @State private var importing = false
    @State private var loading = false

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)

    var body: some View {
        List {
            if !titles.isEmpty {
                Section {
                    Button {
                        Task { @MainActor in
                            importing = true
                            do {
                                _ = try await RecomAccount.importLibrary { importStatus = $0 }
                            } catch {
                                importStatus = error.localizedDescription
                            }
                            importing = false
                        }
                    } label: {
                        HStack {
                            if importing {
                                ProgressView().scaleEffect(0.85)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .foregroundColor(gold)
                            }
                            Text(importStatus)
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(importing)
                }
            }
            Section {
                if titles.isEmpty {
                    Text(message)
                        .foregroundColor(.secondary)
                }
                ForEach(Array(titles.enumerated()), id: \.offset) { _, item in
                    Button { onSelect(item.manga.title) } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: item.manga.metadata?.cover ?? "")) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.secondary.opacity(0.18)
                            }
                            .frame(width: 44, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.manga.title)
                                    .foregroundColor(.primary)
                                    .lineLimit(2)
                                Text(item.status.capitalized)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await load() }
        .navigationTitle("Cloud library")
        .task { await load() }
    }

    @MainActor
    private func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        do {
            titles = try await RecomAccount.library()
            message = "Nothing here yet. Sign in from For You to sync your library."
        } catch {
            message = error.localizedDescription
        }
    }
}

private enum RecomExploreCache {
    struct Entry: Codable {
        let title: String
        let cover: String?
        let banner: String?
    }

    private struct Payload: Codable {
        let savedAt: TimeInterval
        let hasNextPage: Bool
        let items: [Entry]
    }

    private static let key = "recom_explore_results_v2"
    private static let ttl: TimeInterval = 30 * 24 * 60 * 60

    static func load(cacheKey: String) -> ([Entry], Bool)? {
        guard
            let data = UserDefaults.standard.data(forKey: key),
            let dict = try? JSONDecoder().decode([String: Payload].self, from: data),
            let payload = dict[cacheKey],
            Date().timeIntervalSince1970 - payload.savedAt < ttl
        else { return nil }
        return (payload.items, payload.hasNextPage)
    }

    static func save(cacheKey: String, items: [Entry], hasNextPage: Bool) {
        var dict: [String: Payload] = [:]
        if let existing = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([String: Payload].self, from: existing) {
            dict = decoded
        }
        dict[cacheKey] = Payload(savedAt: Date().timeIntervalSince1970, hasNextPage: hasNextPage, items: items)
        if let encoded = try? JSONEncoder().encode(dict) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct RecomExploreView: View {
    let onSelect: (String) -> Void
    @State private var text = ""
    @State private var genre = ""
    @State private var origin = ""
    @State private var status = ""
    @State private var sort = "TRENDING_DESC"
    @State private var entries: [RecomExploreCache.Entry] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = false
    @State private var message: String?

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)
    private let genres = [
        "Action", "Adventure", "Comedy", "Drama", "Fantasy", "Horror", "Mystery",
        "Psychological", "Romance", "Sci-Fi", "Slice of Life", "Sports", "Supernatural", "Thriller"
    ]
    private let gridColumns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    private var cacheKey: String {
        "\(text.lowercased())|\(genre)|\(origin)|\(status)|\(sort)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchBar
                filterBar
                if let message, entries.isEmpty {
                    Text(message)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(32)
                } else if loading && entries.isEmpty {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(0..<9, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.secondary.opacity(0.16))
                                .aspectRatio(2 / 3, contentMode: .fit)
                        }
                    }
                    .shimmering()
                } else {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(entries, id: \.title) { entry in
                            Button { onSelect(entry.title) } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Color.secondary.opacity(0.16)
                                        .aspectRatio(2 / 3, contentMode: .fit)
                                        .overlay(
                                            AsyncImage(url: URL(string: entry.cover ?? entry.banner ?? "")) { image in
                                                image.resizable().scaledToFill()
                                            } placeholder: {
                                                Color.clear
                                            }
                                        )
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                    Text(entry.title + "\n")
                                        .font(.caption.weight(.medium))
                                        .foregroundColor(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if more {
                    Button {
                        Task { await search(next: true, forceRefresh: true) }
                    } label: {
                        Text(loading ? "Loading…" : "Load more")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .disabled(loading)
                }
            }
            .padding(16)
            .frame(maxWidth: 1080)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .refreshable {
            RecomExploreCache.clear()
            await search(next: false, forceRefresh: true)
        }
        .navigationTitle("Explore")
        .task {
            if entries.isEmpty {
                await search(next: false, forceRefresh: false)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
            TextField("Search manga, manhwa, manhua…", text: $text, onCommit: {
                Task { await search(next: false, forceRefresh: false) }
            })
            .disableAutocorrection(true)
            if !text.isEmpty {
                Button {
                    text = ""
                    Task { await search(next: false, forceRefresh: false) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
            }
            Button("Go") {
                Task { await search(next: false, forceRefresh: false) }
            }
            .font(.subheadline.weight(.bold))
            .foregroundColor(gold)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("Any") {
                        genre = ""
                        Task { await search() }
                    }
                    ForEach(genres, id: \.self) { item in
                        Button(item) {
                            genre = item
                            Task { await search() }
                        }
                    }
                } label: {
                    filterChip(genre.isEmpty ? "Genre" : genre, active: !genre.isEmpty)
                }
                Menu {
                    Button("Any") {
                        origin = ""
                        Task { await search() }
                    }
                    Button("Manga") {
                        origin = "JP"
                        Task { await search() }
                    }
                    Button("Manhwa") {
                        origin = "KR"
                        Task { await search() }
                    }
                    Button("Manhua") {
                        origin = "CN"
                        Task { await search() }
                    }
                } label: {
                    let label = ["JP": "Manga", "KR": "Manhwa", "CN": "Manhua"][origin] ?? "Origin"
                    filterChip(label, active: !origin.isEmpty)
                }
                Menu {
                    Button("Any") {
                        status = ""
                        Task { await search() }
                    }
                    Button("Releasing") {
                        status = "RELEASING"
                        Task { await search() }
                    }
                    Button("Finished") {
                        status = "FINISHED"
                        Task { await search() }
                    }
                    Button("On hiatus") {
                        status = "HIATUS"
                        Task { await search() }
                    }
                } label: {
                    let label = ["RELEASING": "Releasing", "FINISHED": "Finished", "HIATUS": "Hiatus"][status] ?? "Status"
                    filterChip(label, active: !status.isEmpty)
                }
                Menu {
                    Button("Trending") {
                        sort = "TRENDING_DESC"
                        Task { await search() }
                    }
                    Button("Most popular") {
                        sort = "POPULARITY_DESC"
                        Task { await search() }
                    }
                    Button("Top rated") {
                        sort = "SCORE_DESC"
                        Task { await search() }
                    }
                } label: {
                    let label = ["POPULARITY_DESC": "Popular", "SCORE_DESC": "Top rated"][sort] ?? "Trending"
                    filterChip(label, active: true)
                }
            }
        }
    }

    private func filterChip(_ title: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(active ? gold.opacity(0.18) : Color(.secondarySystemBackground))
        .foregroundColor(active ? .primary : .secondary)
        .clipShape(Capsule())
    }

    @MainActor
    private func search(next: Bool = false, forceRefresh: Bool = false) async {
        struct Result: Decodable {
            struct Body: Decodable {
                struct Page: Decodable {
                    struct Info: Decodable { let hasNextPage: Bool }
                    struct Cover: Decodable { let extraLarge: String?; let large: String? }
                    struct Media: Decodable {
                        struct Title: Decodable { let english: String?; let romaji: String? }
                        let title: Title
                        let coverImage: Cover
                        let bannerImage: String?
                    }
                    let media: [Media]
                    let pageInfo: Info
                }
                let Page: Page
            }
            let data: Body
        }

        if !next && !forceRefresh, let cached = RecomExploreCache.load(cacheKey: cacheKey) {
            entries = cached.0
            more = cached.1
            page = 1
            message = entries.isEmpty ? "No results" : nil
            return
        }

        loading = true
        defer { loading = false }

        var variables: [String: Any] = ["o": [text.isEmpty ? sort : "SEARCH_MATCH"], "p": next ? page + 1 : 1]
        if !text.isEmpty { variables["s"] = text }
        if !genre.isEmpty { variables["g"] = genre }
        if !origin.isEmpty { variables["c"] = origin }
        if !status.isEmpty { variables["st"] = status }
        let query = """
        query($p:Int,$s:String,$g:String,$c:CountryCode,$st:MediaStatus,$o:[MediaSort]){Page(page:$p,perPage:30){pageInfo{hasNextPage}\
        media(type:MANGA,isAdult:false,search:$s,genre:$g,countryOfOrigin:$c,status:$st,sort:$o){\
        title{english romaji} coverImage{extraLarge large} bannerImage}}}
        """
        do {
            var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
            let (data, _) = try await URLSession.shared.data(for: request)
            let result = try JSONDecoder().decode(Result.self, from: data).data.Page
            if !next { entries = [] }
            var seen = Set(entries.map(\.title))
            for media in result.media {
                guard let title = media.title.english ?? media.title.romaji, seen.insert(title).inserted else { continue }
                entries.append(
                    RecomExploreCache.Entry(
                        title: title,
                        cover: media.coverImage.extraLarge ?? media.coverImage.large,
                        banner: media.bannerImage
                    )
                )
            }
            page = next ? page + 1 : 1
            more = result.pageInfo.hasNextPage
            if !next {
                RecomExploreCache.save(cacheKey: cacheKey, items: entries, hasNextPage: more)
            }
            message = entries.isEmpty ? "No results" : nil
        } catch {
            message = error.localizedDescription
        }
    }
}
