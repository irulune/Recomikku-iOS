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

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if failed {
                    Text("Couldn’t load your picks.")
                    Button("Retry") { Task { await load() } }
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if let top = shelves.first?.items.prefix(5), !top.isEmpty {
                    TabView {
                        ForEach(Array(top)) { pick in
                            Button { preview = pick } label: { cover(pick).overlay(banner(pick), alignment: .bottom) }
                                .buttonStyle(.plain)
                        }
                    }
                    .tabViewStyle(.page)
                    .frame(maxWidth: 600)
                    .frame(height: 420)
                    .frame(maxWidth: .infinity)
                }
                ForEach(shelves, id: \.name) { shelf in
                    Text(shelf.name).font(.title2.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(Array(shelf.items.enumerated()), id: \.element.id) { index, pick in
                                HStack(alignment: .bottom, spacing: 2) {
                                    if shelf.name == shelves.first?.name && index < 10 {
                                        Text("\(index + 1)").font(.system(size: 56, weight: .heavy))
                                    }
                                    card(pick)
                                }
                            }
                        }
                    }
                }
            }
            .padding()
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .background(Color(red: 0.05, green: 0.08, blue: 0.18).ignoresSafeArea())
        .foregroundColor(.white)
        .accentColor(Color(red: 0.91, green: 0.72, blue: 0.29))
        .navigationTitle("For You")
        .toolbar {
            NavigationLink(destination: RecomExploreView(onSelect: onSelect)) { Image(systemName: "magnifyingglass") }
            NavigationLink(destination: CloudLibraryView(onSelect: onSelect)) { Image(systemName: "icloud") }
            Button { showAccount = true } label: { Image(systemName: "person.crop.circle") }
        }
        .sheet(isPresented: $showAccount, onDismiss: { Task { await load() } }) { RecomAccountView() }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } })) {
            if let preview { sheet(preview) }
        }
        .onAppear {
            if !UserDefaults.standard.bool(forKey: "recom.welcomed") {
                UserDefaults.standard.set(true, forKey: "recom.welcomed")
                showAccount = true
            }
        }
        .task { if shelves.isEmpty { await load() } }
    }

    private func card(_ pick: Pick) -> some View {
        Button { preview = pick } label: {
            VStack(alignment: .leading) {
                cover(pick)
                .frame(width: 130, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(pick.title).font(.caption).lineLimit(2)
            }
            .frame(width: 130)
        }
        .buttonStyle(.plain)
    }

    private func cover(_ pick: Pick) -> some View {
        AsyncImage(url: URL(string: pick.cover)) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Color.secondary.opacity(0.2)
        }
    }

    private func banner(_ pick: Pick) -> some View {
        Text(pick.title).font(.title2.bold()).foregroundColor(.white)
            .frame(maxWidth: .infinity).padding(.vertical, 40).background(Color.black.opacity(0.6))
    }

    private func sheet(_ pick: Pick) -> some View {
        VStack(spacing: 16) {
            cover(pick).frame(width: 200, height: 290).clipShape(RoundedRectangle(cornerRadius: 16))
            Text(pick.title).font(.title2.bold()).multilineTextAlignment(.center)
            Button("Find on my sources") {
                preview = nil
                onSelect(pick.title)
            }
            RecomRatingView(title: pick.title)
            Button("Close") { preview = nil }
        }
        .padding()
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
