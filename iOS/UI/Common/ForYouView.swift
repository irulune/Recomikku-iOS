import SwiftUI

struct ForYouView: View {
    struct Pick: Decodable, Identifiable {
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

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if failed {
                    Text("Couldn’t load your picks.")
                    Button("Retry") { Task { await load() } }
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                ForEach(shelves, id: \.name) { shelf in
                    Text(shelf.name).font(.title2.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(shelf.items) { card($0) }
                        }
                    }
                }
            }
            .padding()
        }
        .navigationTitle("For You")
        .toolbar {
            NavigationLink(destination: CloudLibraryView(onSelect: onSelect)) { Image(systemName: "icloud") }
            Button { showAccount = true } label: { Image(systemName: "person.crop.circle") }
        }
        .sheet(isPresented: $showAccount, onDismiss: { Task { await load() } }) { RecomAccountView() }
        .task { if shelves.isEmpty { await load() } }
    }

    private func card(_ pick: Pick) -> some View {
        Button { onSelect(pick.title) } label: {
            VStack(alignment: .leading) {
                AsyncImage(url: URL(string: pick.cover)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.2)
                }
                .frame(width: 130, height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                Text(pick.title).font(.caption).lineLimit(2)
            }
            .frame(width: 130)
        }
        .buttonStyle(.plain)
    }

    @MainActor
    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        let library = CoreDataManager.shared.getLibraryManga().compactMap { $0.manga?.toManga() }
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

    var body: some View {
        List {
            if titles.isEmpty { Text(message) }
            ForEach(Array(titles.enumerated()), id: \.offset) { _, item in
                Button { onSelect(item.manga.title) } label: {
                    VStack(alignment: .leading) {
                        Text(item.manga.title)
                        Text(item.status).font(.caption).foregroundColor(.secondary)
                    }
                }
            }
        }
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
