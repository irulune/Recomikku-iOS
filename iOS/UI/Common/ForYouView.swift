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
    private let ticker = Timer.publish(every: 6, on: .main, in: .common).autoconnect()
    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)
    private let navy = Color(red: 0.05, green: 0.08, blue: 0.18)

    private var visible: [Shelf] { shelves.filter { !$0.items.isEmpty } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if failed {
                    VStack(spacing: 16) {
                        Text("Couldn’t load your picks.")
                        Button("Retry") { Task { await load() } }.buttonStyle(.borderedProminent)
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
            .padding(.bottom, 24)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .background(navy.ignoresSafeArea())
        .foregroundColor(.white)
        .accentColor(gold)
        .navigationTitle("For You")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink(destination: RecomExploreView(onSelect: onSelect)) { Image(systemName: "magnifyingglass") }
            NavigationLink(destination: CloudLibraryView(onSelect: onSelect)) { Image(systemName: "icloud") }
            Button { showAccount = true } label: { Image(systemName: "person.crop.circle") }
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
        VStack(spacing: 12) {
            TabView(selection: $page) {
                ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                    Button { select(pick) } label: {
                        cover(pick)
                            .scaleEffect(page == index && !reduceMotion ? 1.08 : 1)
                            .animation(.linear(duration: 6.5), value: page)
                            .clipped()
                            .overlay(LinearGradient(
                                stops: [.init(color: .clear, location: 0.45), .init(color: navy, location: 1)],
                                startPoint: .top, endPoint: .bottom))
                            .overlay(VStack(alignment: .leading, spacing: 6) {
                                Text("Top pick for you").font(.subheadline.weight(.semibold)).foregroundColor(gold)
                                Text(pick.title).font(.title.bold()).lineLimit(2).multilineTextAlignment(.leading)
                            }.padding(20), alignment: .bottomLeading)
                    }
                    .buttonStyle(PressStyle())
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: min(UIScreen.main.bounds.height * 0.66, 620))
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

    private func row(_ shelf: Shelf, ranked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shelf.name).font(.title3.weight(.semibold)).padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 13) {
                    ForEach(Array(shelf.items.prefix(ranked ? 10 : shelf.items.count).enumerated()), id: \.element.id) { index, pick in
                        HStack(alignment: .bottom, spacing: 2) {
                            if ranked {
                                Text("\(index + 1)").font(.system(size: 80, weight: .black)).foregroundColor(gold)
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
            RoundedRectangle(cornerRadius: 24).frame(height: 420)
            HStack(spacing: 13) {
                ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 14).aspectRatio(2 / 3, contentMode: .fit) }
            }
        }
        .foregroundColor(Color.white.opacity(0.08))
        .padding(.horizontal, 20)
    }

    private func card(_ pick: Pick) -> some View {
        Button { select(pick) } label: {
            VStack(alignment: .leading, spacing: 8) {
                cover(pick)
                    .frame(width: 118, height: 177)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                Text(pick.title + "\n").font(.caption).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(width: 118)
        }
        .buttonStyle(PressStyle())
    }

    private func cover(_ pick: Pick) -> some View {
        Color.white.opacity(0.08)
            .overlay(AsyncImage(url: URL(string: pick.cover)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.clear
            })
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
                    cover(pick).frame(width: 112, height: 168).clipShape(RoundedRectangle(cornerRadius: 14))
                    Text(pick.title).font(.title2.bold())
                    Spacer(minLength: 0)
                }
                Button {
                    preview = nil
                    onSelect(pick.title)
                } label: {
                    Text("Find on my sources").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                RecomRatingView(title: pick.title)
                Button("Close") { preview = nil }
            }
            .padding(20)
        }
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
    @State private var importStatus = "Sync to app"
    @State private var importing = false

    var body: some View {
        List {
            if titles.isEmpty { Text(message) }
            if !titles.isEmpty {
                Button(importStatus) {
                    Task { @MainActor in
                        importing = true
                        do {
                            try await RecomAccount.importLibrary { importStatus = $0 }
                        } catch {
                            importStatus = error.localizedDescription
                        }
                        importing = false
                    }
                }
                .disabled(importing)
            }
            ForEach(Array(titles.enumerated()), id: \.offset) { _, item in
                Button { onSelect(item.manga.title) } label: {
                    VStack(alignment: .leading) {
                        Text(item.manga.title)
                        Text(item.status).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
        .frame(maxWidth: 800)
        .navigationTitle("Cloud library")
        .task {
            do {
                titles = try await RecomAccount.library()
                message = "Nothing here. Sign in from For You to see your library."
            } catch {
                message = error.localizedDescription
            }
        }
    }
}

struct RecomExploreView: View {
    let onSelect: (String) -> Void
    @State private var text = ""
    @State private var genre = ""
    @State private var origin = ""
    @State private var status = ""
    @State private var titles: [String] = []
    @State private var covers: [String: String] = [:]
    @State private var sort = "TRENDING_DESC"
    @State private var page = 1
    @State private var more = false
    @State private var message: String?

    var body: some View {
        List {
            TextField("Search titles", text: $text, onCommit: { Task { await search() } })
            Picker("Genre", selection: $genre) {
                Text("Any").tag("")
                ForEach(["Action", "Adventure", "Comedy", "Drama", "Fantasy", "Horror", "Mystery", "Psychological",
                         "Romance", "Sci-Fi", "Slice of Life", "Sports", "Supernatural", "Thriller"], id: \.self) { Text($0).tag($0) }
            }
            Picker("Origin", selection: $origin) {
                Text("Any").tag("")
                Text("Manga").tag("JP")
                Text("Manhwa").tag("KR")
                Text("Manhua").tag("CN")
            }
            Picker("Status", selection: $status) {
                Text("Any").tag("")
                Text("Releasing").tag("RELEASING")
                Text("Finished").tag("FINISHED")
                Text("On hiatus").tag("HIATUS")
            }
            Picker("Sort", selection: $sort) {
                Text("Trending").tag("TRENDING_DESC")
                Text("Most popular").tag("POPULARITY_DESC")
                Text("Top rated").tag("SCORE_DESC")
            }
            Button("Search") { Task { await search() } }
            if let message { Text(message) }
            ForEach(titles, id: \.self) { title in
                Button { onSelect(title) } label: {
                    HStack {
                        AsyncImage(url: URL(string: covers[title] ?? "")) { $0.resizable().scaledToFill() } placeholder: {
                            Color.secondary.opacity(0.2)
                        }
                        .frame(width: 44, height: 64)
                        .clipped()
                        Text(title)
                    }
                }
            }
            if more { Button("Load more") { Task { await search(next: true) } } }
        }
        .frame(maxWidth: 800)
        .navigationTitle("Explore")
    }

    @MainActor
    private func search(next: Bool = false) async {
        struct Result: Decodable {
            struct Body: Decodable {
                struct Page: Decodable {
                    struct Info: Decodable { let hasNextPage: Bool }
                    struct Cover: Decodable { let large: String? }
                    struct Media: Decodable {
                        struct Title: Decodable { let english: String?; let romaji: String? }
                        let title: Title
                        let coverImage: Cover
                    }
                    let media: [Media]
                    let pageInfo: Info
                }
                let Page: Page
            }
            let data: Body
        }
        var variables: [String: Any] = ["o": [text.isEmpty ? sort : "SEARCH_MATCH"], "p": next ? page + 1 : 1]
        if !text.isEmpty { variables["s"] = text }
        if !genre.isEmpty { variables["g"] = genre }
        if !origin.isEmpty { variables["c"] = origin }
        if !status.isEmpty { variables["st"] = status }
        let query = """
        query($p:Int,$s:String,$g:String,$c:CountryCode,$st:MediaStatus,$o:[MediaSort]){Page(page:$p,perPage:30){pageInfo{hasNextPage}\
        media(type:MANGA,isAdult:false,search:$s,genre:$g,countryOfOrigin:$c,status:$st,sort:$o){title{english romaji} coverImage{large}}}}
        """
        do {
            var request = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])
            let (data, _) = try await URLSession.shared.data(for: request)
            let result = try JSONDecoder().decode(Result.self, from: data).data.Page
            if !next { titles = [] }
            for media in result.media {
                guard let title = media.title.english ?? media.title.romaji, !titles.contains(title) else { continue }
                titles.append(title)
                covers[title] = media.coverImage.large
            }
            page = next ? page + 1 : 1
            more = result.pageInfo.hasNextPage
            message = titles.isEmpty ? "No results" : nil
        } catch {
            message = error.localizedDescription
        }
    }
}
