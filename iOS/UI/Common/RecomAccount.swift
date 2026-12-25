import AidokuRunner
import CoreData
import SwiftUI
import WebKit

/// Recom sign-in. The session is kept in the Keychain and sent to the site as its auth cookie.
enum RecomAccount {
    private static let supabase = "https://tctufwyzazypjzwwioip.supabase.co"
    private static let key = "sb_publishable_69xpmH4jMupVhMQkKwVx3g_fji10dvZ"
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "recom.session"
    ]

    private static var session: Data? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData as String: true]) { $1 }
        SecItemCopyMatching(request as CFDictionary, &result)
        return result as? Data
    }

    static var signedIn: Bool { session != nil }

    private static func save(_ data: Data?) {
        SecItemDelete(query as CFDictionary)
        if let data {
            SecItemAdd(query.merging([kSecValueData as String: data]) { $1 } as CFDictionary, nil)
        }
    }

    private static func call(_ path: String, _ body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: URL(string: supabase + path)!)
        request.httpMethod = "POST"
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = (json?["msg"] ?? json?["error_description"]) as? String
            throw NSError(domain: "Recom", code: status, userInfo: [NSLocalizedDescriptionKey: message ?? "HTTP \(status)"])
        }
        return data
    }

    static func signIn(email: String, password: String) async throws {
        save(try await call("/auth/v1/token?grant_type=password", ["email": email, "password": password]))
    }

    /// Returns false when the email still has to be confirmed.
    static func signUp(username: String, email: String, password: String) async throws -> Bool {
        let free = try await call("/rest/v1/rpc/username_available", ["name": username])
        guard String(data: free, encoding: .utf8) == "true" else {
            throw NSError(domain: "Recom", code: 0, userInfo: [NSLocalizedDescriptionKey: "That username is taken or invalid"])
        }
        let data = try await call("/auth/v1/signup", ["email": email, "password": password, "data": ["username": username]])
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard json?["access_token"] != nil else { return false }
        save(data)
        return true
    }

    static func signOut() { save(nil) }

    /// The Cookie header for getrecom.vercel.app, refreshing the session when it is about to expire.
    static func cookie() async -> String? {
        guard var data = session else { return nil }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let expires = json?["expires_at"] as? Double, expires < Date().timeIntervalSince1970 + 60 {
            guard
                let refresh = json?["refresh_token"] as? String,
                let next = try? await call("/auth/v1/token?grant_type=refresh_token", ["refresh_token": refresh])
            else { return nil }
            save(next)
            data = next
        }
        let value = "base64-" + data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let name = "sb-tctufwyzazypjzwwioip-auth-token"
        let chars = Array(value)
        let parts = stride(from: 0, to: chars.count, by: 3180).map { String(chars[$0..<min($0 + 3180, chars.count)]) }
        if parts.count == 1 { return "\(name)=\(value)" }
        return parts.enumerated().map { "\(name).\($0.offset)=\($0.element)" }.joined(separator: "; ")
    }
}

struct RecomAccountView: View {
    @Environment(\.presentationMode) private var presentation
    @State private var creating = false
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var busy = false
    @State private var signedIn = false

    var body: some View {
        NavigationView {
            Form {
                if RecomAccount.signedIn || signedIn {
                    NavigationLink("Choose genres", destination: RecomTasteView())
                    RecomSyncButton()
                    Button("Sign out") {
                        RecomAccount.signOut()
                        presentation.wrappedValue.dismiss()
                    }
                } else {
                    if creating { TextField("Username", text: $username).autocapitalization(.none) }
                    TextField("Email", text: $email).keyboardType(.emailAddress).autocapitalization(.none)
                    SecureField("Password", text: $password)
                    Button(creating ? "Create account" : "Sign in") { Task { await submit() } }
                        .disabled(busy)
                    Button(creating ? "I have an account" : "Sign up") { creating.toggle() }
                    NavigationLink("Continue with AniList") {
                        RecomWebLogin { signedIn = true }
                    }
                    if let message { Text(message) }
                }
            }
            .navigationTitle("Recom account")
            .toolbar { Button(signedIn || RecomAccount.signedIn ? "Done" : "Skip") { presentation.wrappedValue.dismiss() } }
        }
    }

    @MainActor
    private func submit() async {
        busy = true
        defer { busy = false }
        do {
            if creating {
                guard try await RecomAccount.signUp(username: username, email: email, password: password) else {
                    message = "Check your email to confirm your account."
                    return
                }
            } else {
                try await RecomAccount.signIn(email: email, password: password)
            }
            signedIn = true
        } catch {
            message = error.localizedDescription
        }
    }
}

extension RecomAccount {
    /// Sends one title’s reading history to Recom. Incognito reading is not sent.
    static func sync(sourceId: String, mangaId: String) async {
        guard !UserDefaults.standard.bool(forKey: "General.incognitoMode"), let cookie = await cookie() else { return }
        let item: [String: Any]? = await CoreDataManager.shared.container.performBackgroundTask { context in
            guard let manga = CoreDataManager.shared.getManga(sourceId: sourceId, mangaId: mangaId, context: context)?.toNewManga()
            else { return nil }
            let history = CoreDataManager.shared.getHistoryForManga(sourceId: sourceId, mangaId: mangaId, context: context)
            var states: [Double: (finished: Bool, page: Int)] = [:]
            for entry in history {
                guard let number = entry.chapter?.chapter?.doubleValue, number >= 0 else { continue }
                let finished = entry.completed || states[number]?.finished == true
                let page = max(Int(entry.progress), states[number]?.page ?? 0)
                if finished || page > 0 { states[number] = (finished, page) }
            }
            guard !states.isEmpty else { return nil }
            let latest = states.filter { $0.value.finished }.keys.max() ?? 0
            let request = ChapterObject.fetchRequest()
            request.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", sourceId, mangaId)
            let last = ((try? context.fetch(request)) ?? [])
                .compactMap { ($0 as? ChapterObject)?.chapter?.doubleValue }
                .max() ?? latest
            return [
                "title": manga.title,
                "chapter": Int(latest),
                "done": manga.status == .completed && latest > 0 && latest >= last,
                "chapters": states.map {
                    ["number": $0.key, "finished": $0.value.finished, "page": $0.value.finished ? 0 : $0.value.page] as [String: Any]
                }
            ]
        }
        guard let item else { return }
        var request = URLRequest(url: URL(string: "https://getrecom.vercel.app/api/sync")!)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Recomikku")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["items": [item]])
        _ = try? await URLSession.shared.data(for: request)
    }
}

/// Waits for page turns to settle before syncing.
actor RecomSyncQueue {
    static let shared = RecomSyncQueue()
    private var pending: [String: Task<Void, Never>] = [:]

    func schedule(sourceId: String, mangaId: String) {
        let id = sourceId + "\n" + mangaId
        pending[id]?.cancel()
        pending[id] = Task {
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            await RecomAccount.sync(sourceId: sourceId, mangaId: mangaId)
        }
    }
}

struct CloudTitle: Decodable {
    struct Info: Decodable {
        struct Metadata: Decodable { let cover: String? }
        let title: String
        let metadata: Metadata?
    }
    let status: String
    let manga: Info
}

extension RecomAccount {
    static func library() async throws -> [CloudTitle] {
        guard
            await cookie() != nil,
            let data = session,
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let token = json["access_token"] as? String
        else { return [] }
        let path = "/rest/v1/user_library?select=status,manga(title,metadata)&order=updated_at.desc&limit=1000"
        var request = URLRequest(url: URL(string: supabase + path)!)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (body, _) = try await URLSession.shared.data(for: request)
        return try JSONDecoder().decode([CloudTitle].self, from: body)
    }
}

extension RecomAccount {
    static func rate(title: String, rating: Int) async -> Bool {
        guard let cookie = await cookie() else { return false }
        var request = URLRequest(url: URL(string: "https://getrecom.vercel.app/api/rate")!)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Recomikku")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["title": title, "rating": rating])
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

struct RecomRatingView: View {
    let title: String
    @State private var label = "Rate"

    var body: some View {
        if RecomAccount.signedIn {
            Menu(label) {
                ForEach(1...10, id: \.self) { score in
                    Button("\(score)") {
                        Task { @MainActor in
                            let saved = await RecomAccount.rate(title: title, rating: score)
                            label = saved ? "Rated \(score)/10" : "Couldn’t save, try again"
                        }
                    }
                }
            }
            .task {
                let saved = await RecomAccount.rating(title: title)
                if saved > 0 { label = "Rated \(saved)/10" }
            }
        }
    }
}

extension RecomAccount {
    /// Replaces the taste chosen on Recom, using the same tables as the website.
    static func saveTaste(genres: Set<String>, styles: Set<String>, tropes: Set<String>, origins: Set<String>) async throws {
        guard
            await cookie() != nil,
            let data = session,
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let token = json["access_token"] as? String,
            let id = (json["user"] as? [String: Any])?["id"] as? String
        else { throw URLError(.userAuthenticationRequired) }
        func send(_ method: String, _ path: String, _ body: Any? = nil) async throws {
            var request = URLRequest(url: URL(string: supabase + "/rest/v1/" + path)!)
            request.httpMethod = method
            request.setValue(key, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("resolution=merge-duplicates", forHTTPHeaderField: "Prefer")
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
            let (_, response) = try await URLSession.shared.data(for: request)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
                throw URLError(.badServerResponse)
            }
        }
        for (table, column, values) in [
            ("user_genres", "genre", genres), ("user_art_preferences", "style", styles), ("user_tropes", "trope", tropes)
        ] {
            try await send("DELETE", "\(table)?user_id=eq.\(id)")
            if !values.isEmpty { try await send("POST", table, values.map { ["user_id": id, column: $0] }) }
        }
        var request = URLRequest(url: URL(string: supabase + "/rest/v1/user_preferences?select=reading")!)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (old, _) = try await URLSession.shared.data(for: request)
        let rows = (try JSONSerialization.jsonObject(with: old)) as? [[String: Any]]
        var reading = rows?.first?["reading"] as? [String: Any] ?? [:]
        reading["origins"] = Array(origins)
        let row: [String: Any] = ["user_id": id, "onboarding_completed": true, "reading": reading]
        try await send("POST", "user_preferences?on_conflict=user_id", row)
    }
}

struct RecomTasteView: View {
    private let sections: [(String, [String])] = [
        ("Which genres do you reach for? Choose at least three.", [
            "Action", "Adventure", "Comedy", "Drama", "Fantasy", "Horror", "Mystery",
            "Psychological", "Romance", "Sci-Fi", "Slice of Life", "Sports", "Supernatural", "Thriller"
        ]),
        ("Art you like looking at", [
            "Clean and detailed", "Soft and delicate", "Dark and gritty", "Bold action lines", "Full-color webtoon", "Retro"
        ]),
        ("Tropes", [
            "Isekai", "Reincarnation", "Time Manipulation", "Revenge", "Villainess", "School",
            "Dungeon", "Cultivation", "Found Family", "Post-Apocalyptic", "Super Power", "Martial Arts"
        ]),
        ("What do you read? Leave empty for all.", ["JP", "KR", "CN"])
    ]
    private let names = ["JP": "Manga (Japan)", "KR": "Manhwa (Korea)", "CN": "Manhua (China)"]
    @State private var chosen: Set<String> = []
    @State private var status: String?

    private func picked(_ section: Int) -> Set<String> { chosen.intersection(sections[section].1) }

    var body: some View {
        List {
            ForEach(sections, id: \.0) { title, options in
                Section(header: Text(title)) {
                    ForEach(options, id: \.self) { option in
                        Button {
                            chosen.formSymmetricDifference([option])
                        } label: {
                            HStack {
                                Text(names[option] ?? option)
                                Spacer()
                                if chosen.contains(option) { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }
            Button("Save (replaces your Recom taste)") {
                Task { @MainActor in
                    do {
                        try await RecomAccount.saveTaste(
                            genres: picked(0), styles: picked(1), tropes: picked(2), origins: picked(3)
                        )
                        status = "Saved"
                    } catch {
                        status = error.localizedDescription
                    }
                }
            }
            .disabled(picked(0).count < 3)
            if let status { Text(status) }
        }
        .navigationTitle("Your taste")
    }
}

extension RecomAccount {
    static func rating(title: String) async -> Int {
        guard let cookie = await cookie() else { return 0 }
        var url = URLComponents(string: "https://getrecom.vercel.app/api/rate")!
        url.queryItems = [URLQueryItem(name: "title", value: title)]
        var request = URLRequest(url: url.url!)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return 0 }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return json?["rating"] as? Int ?? 0
    }
}

extension RecomAccount {
    @MainActor
    static func syncLibrary() async {
        let ids = CoreDataManager.shared.getLibraryManga().compactMap { item in
            item.manga.map { ($0.sourceId, $0.id) }
        }
        for (sourceId, mangaId) in ids {
            await sync(sourceId: sourceId, mangaId: mangaId)
        }
    }
}

struct RecomSyncButton: View {
    @State private var label = "Sync library to Recom"
    @State private var busy = false

    var body: some View {
        Button(label) {
            Task { @MainActor in
                busy = true
                await RecomAccount.syncLibrary()
                label = "Sync finished"
                busy = false
            }
        }
        .disabled(busy)
    }
}

/// AniList sign-in runs on the Recom site. The session cookie it sets is then kept like an email session.
struct RecomWebLogin: UIViewRepresentable {
    let onSignedIn: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onSignedIn) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: URL(string: "https://getrecom.vercel.app/auth/anilist")!))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onSignedIn: () -> Void
        private var done = false

        init(_ onSignedIn: @escaping () -> Void) { self.onSignedIn = onSignedIn }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                guard !self.done, RecomAccount.adopt(cookies) else { return }
                self.done = true
                self.onSignedIn()
            }
        }
    }
}

extension RecomAccount {
    static func adopt(_ cookies: [HTTPCookie]) -> Bool {
        let name = "sb-tctufwyzazypjzwwioip-auth-token"
        var values: [String: String] = [:]
        for cookie in cookies where cookie.domain.hasSuffix("getrecom.vercel.app") { values[cookie.name] = cookie.value }
        var raw = values[name] ?? ""
        var index = 0
        while values[name] == nil, let part = values["\(name).\(index)"] {
            raw += part
            index += 1
        }
        let data: Data?
        if raw.hasPrefix("base64-") {
            var text = String(raw.dropFirst(7))
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            text += String(repeating: "=", count: (4 - text.count % 4) % 4)
            data = Data(base64Encoded: text)
        } else {
            data = raw.removingPercentEncoding?.data(using: .utf8)
        }
        guard
            let data,
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            json["access_token"] != nil
        else { return false }
        save(data)
        return true
    }
}

extension RecomAccount {
    /// Adds cloud titles to the app library when an installed source has an exact title match.
    @MainActor
    static func importLibrary(progress: (String) -> Void) async throws {
        let cloud = try await library().map { $0.manga.title }
        var owned = Set(CoreDataManager.shared.getLibraryManga().compactMap { $0.manga?.toNewManga().title.lowercased() })
        var added = 0
        for (index, title) in cloud.enumerated() where !owned.contains(title.lowercased()) {
            progress("Searching \(index + 1) of \(cloud.count)…")
            for source in SourceManager.shared.sources {
                let result = try? await source.getSearchMangaList(query: title, page: 1, filters: [])
                guard let match = result?.entries.first(where: { $0.title.lowercased() == title.lowercased() }) else { continue }
                await MangaManager.shared.addToLibrary(manga: match, fetchMangaDetails: true)
                owned.insert(title.lowercased())
                added += 1
                break
            }
        }
        progress("Added \(added) titles")
    }
}
