import AidokuRunner
import CoreData
import SwiftUI
import WebKit

struct RecomProfileData {
    let username: String
    let email: String
    let genres: [String]
    let styles: [String]
    let tropes: [String]
    let origins: [String]
    let cloudCounts: [String: Int]

    var totalCloud: Int {
        cloudCounts.values.reduce(0, +)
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

/// Recom sign-in and cloud sync. The session is kept in the Keychain and sent to the site as its auth cookie.
enum RecomAccount {
    private static let supabase = "https://tctufwyzazypjzwwioip.supabase.co"
    private static let key = "sb_publishable_69xpmH4jMupVhMQkKwVx3g_fji10dvZ"
    private static let site = "https://getrecom.vercel.app"
    private static let lastSyncKey = "recom.lastSyncAt"
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "recom.session"
    ]
    private static var launched = false

    private static var session: Data? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData as String: true]) { $1 }
        SecItemCopyMatching(request as CFDictionary, &result)
        return result as? Data
    }

    static var signedIn: Bool { session != nil }

    static var lastSyncAt: TimeInterval {
        UserDefaults.standard.double(forKey: lastSyncKey)
    }

    static var lastSyncText: String? {
        let timestamp = lastSyncAt
        guard timestamp > 0 else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    private static func markSynced() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastSyncKey)
    }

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

    private static func supabaseGet(_ path: String, token: String) async throws -> Data {
        var request = URLRequest(url: URL(string: supabase + path)!)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func accessToken() async -> String? {
        guard
            await cookie() != nil,
            let data = session,
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        return json["access_token"] as? String
    }

    static func signIn(email: String, password: String) async throws {
        save(try await call("/auth/v1/token?grant_type=password", ["email": email, "password": password]))
    }

    /// Returns false when the email still has to be confirmed.
    static func signUp(username: String, email: String, password: String) async throws -> Bool {
        let free = try await call("/rest/v1/rpc/username_available", ["name": username])
        let trimmed = String(data: free, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == "true" else {
            throw NSError(domain: "Recom", code: 0, userInfo: [NSLocalizedDescriptionKey: "That username is taken or invalid"])
        }
        let data = try await call("/auth/v1/signup", ["email": email, "password": password, "data": ["username": username]])
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard json?["access_token"] != nil else { return false }
        save(data)
        return true
    }

    static func signOut() {
        save(nil)
        UserDefaults.standard.removeObject(forKey: lastSyncKey)
    }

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

// MARK: - Sync & Cloud API
extension RecomAccount {
    /// Runs once per app launch: pushes library, history, and recent updates, then imports cloud titles.
    static func launchSync() {
        guard !launched else { return }
        launched = true
        Task {
            guard signedIn else {
                launched = false
                return
            }
            _ = await syncLibrary(includeAll: true)
            _ = try? await importLibrary { _ in }
        }
    }

    private static func buildSyncItem(
        sourceId: String,
        mangaId: String,
        allowEmpty: Bool,
        context: NSManagedObjectContext
    ) -> [String: Any]? {
        guard let manga = CoreDataManager.shared.getManga(sourceId: sourceId, mangaId: mangaId, context: context)?.toNewManga() else {
            return nil
        }
        let history = CoreDataManager.shared.getHistoryForManga(sourceId: sourceId, mangaId: mangaId, context: context)
        var states: [Double: (finished: Bool, page: Int)] = [:]
        for entry in history {
            guard let number = entry.chapter?.chapter?.doubleValue, number >= 0 else { continue }
            let finished = entry.completed || states[number]?.finished == true
            let page = max(Int(entry.progress), states[number]?.page ?? 0)
            if finished || page > 0 { states[number] = (finished, page) }
        }
        if !allowEmpty && states.isEmpty { return nil }
        let latest = states.filter { $0.value.finished }.keys.max() ?? 0
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", sourceId, mangaId)
        let last = ((try? context.fetch(request)) ?? [])
            .compactMap { ($0 as? ChapterObject)?.chapter?.doubleValue }
            .max() ?? latest
        return [
            "title": manga.title,
            "chapter": max(Int(latest), 0),
            "done": manga.status == .completed && latest > 0 && latest >= last,
            "chapters": states.map {
                ["number": $0.key, "finished": $0.value.finished, "page": $0.value.finished ? 0 : $0.value.page] as [String: Any]
            }
        ]
    }

    private static func postSync(items: [[String: Any]], cookie: String) async -> Bool {
        guard !items.isEmpty else { return true }
        var allSucceeded = true
        for start in stride(from: 0, to: items.count, by: 20) {
            let batch = Array(items[start..<min(start + 20, items.count)])
            var request = URLRequest(url: URL(string: "\(site)/api/sync")!)
            request.httpMethod = "POST"
            request.setValue("1", forHTTPHeaderField: "X-Recomikku")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            request.httpBody = try? JSONSerialization.data(withJSONObject: ["items": batch])
            guard
                let (_, response) = try? await URLSession.shared.data(for: request),
                let code = (response as? HTTPURLResponse)?.statusCode,
                (200..<300).contains(code)
            else {
                allSucceeded = false
                continue
            }
        }
        return allSucceeded
    }

    /// Sends one title's reading history to Recom. Incognito reading is not sent.
    static func sync(sourceId: String, mangaId: String, allowEmpty: Bool = false) async {
        guard !UserDefaults.standard.bool(forKey: "General.incognitoMode"), let cookie = await cookie() else { return }
        let item: [String: Any]? = await CoreDataManager.shared.container.performBackgroundTask { context in
            buildSyncItem(sourceId: sourceId, mangaId: mangaId, allowEmpty: allowEmpty, context: context)
        }
        guard let item else { return }
        if await postSync(items: [item], cookie: cookie) {
            markSynced()
        }
    }

    /// Automatically syncs manga that received new chapter updates during a library refresh.
    static func pushUpdates(identifiers: [MangaIdentifier]) async {
        guard !identifiers.isEmpty, signedIn, !UserDefaults.standard.bool(forKey: "General.incognitoMode") else { return }
        guard let cookie = await cookie() else { return }
        let unique = Array(Set(identifiers))
        let items: [[String: Any]] = await CoreDataManager.shared.container.performBackgroundTask { context in
            unique.compactMap { id in
                buildSyncItem(sourceId: id.sourceKey, mangaId: id.mangaKey, allowEmpty: true, context: context)
            }
        }
        if await postSync(items: items, cookie: cookie) {
            markSynced()
        }
    }

    /// Pushes all library titles, reading history entries, and recent 30-day updates to Recom/Supabase.
    @discardableResult
    static func syncLibrary(includeAll: Bool = true) async -> Int? {
        guard let cookie = await cookie() else { return nil }
        let cutoff = Date().addingTimeInterval(-(30 * 24 * 60 * 60))
        let items: [[String: Any]] = await CoreDataManager.shared.container.performBackgroundTask { context in
            var seen = Set<String>()
            var ids: [(String, String)] = []

            func append(_ sourceId: String, _ mangaId: String) {
                guard !sourceId.isEmpty, !mangaId.isEmpty else { return }
                let key = sourceId + "\n" + mangaId
                if seen.insert(key).inserted {
                    ids.append((sourceId, mangaId))
                }
            }

            for item in CoreDataManager.shared.getLibraryManga(context: context) {
                if let manga = item.manga {
                    append(manga.sourceId, manga.id)
                }
            }
            for entry in CoreDataManager.shared.getHistory(context: context) {
                append(entry.sourceId, entry.mangaId)
            }
            for update in CoreDataManager.shared.getRecentMangaUpdates(limit: 500, offset: 0, context: context) {
                if let date = update.date, date < cutoff { continue }
                append(update.sourceId ?? "", update.mangaId ?? "")
            }

            return ids.compactMap { sourceId, mangaId in
                buildSyncItem(sourceId: sourceId, mangaId: mangaId, allowEmpty: includeAll, context: context)
            }
        }
        if items.isEmpty {
            markSynced()
            return 0
        }
        let ok = await postSync(items: items, cookie: cookie)
        if ok { markSynced() }
        return ok ? items.count : nil
    }

    static func forceSyncAll() async -> Int? {
        await syncLibrary(includeAll: true)
    }

    static func library() async throws -> [CloudTitle] {
        guard let token = await accessToken() else { return [] }
        let path = "/rest/v1/user_library?select=status,manga(title,metadata)&order=updated_at.desc&limit=1000"
        let body = try await supabaseGet(path, token: token)
        return try JSONDecoder().decode([CloudTitle].self, from: body)
    }

    static func profile() async -> RecomProfileData? {
        guard let token = await accessToken() else { return nil }
        guard
            let userData = try? await supabaseGet("/auth/v1/user", token: token),
            let user = (try? JSONSerialization.jsonObject(with: userData)) as? [String: Any]
        else { return nil }
        let email = user["email"] as? String ?? ""
        let meta = user["user_metadata"] as? [String: Any]
        let rawName = (meta?["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let fallback = email.components(separatedBy: "@").first ?? ""
        let username = rawName.isEmpty ? (fallback.isEmpty ? "Reader" : fallback) : rawName

        func listColumn(_ path: String, _ column: String) async -> [String] {
            guard
                let data = try? await supabaseGet(path, token: token),
                let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
            else { return [] }
            return rows.compactMap { row in
                guard let value = row[column] as? String, !value.isEmpty else { return nil }
                return value
            }
        }

        async let genres = listColumn("/rest/v1/user_genres?select=genre", "genre")
        async let styles = listColumn("/rest/v1/user_art_preferences?select=style", "style")
        async let tropes = listColumn("/rest/v1/user_tropes?select=trope", "trope")
        async let origins = fetchOrigins(token: token)
        async let counts = fetchCloudCounts(token: token)

        return RecomProfileData(
            username: username,
            email: email,
            genres: await genres,
            styles: await styles,
            tropes: await tropes,
            origins: await origins,
            cloudCounts: await counts
        )
    }

    private static func fetchOrigins(token: String) async -> [String] {
        guard
            let data = try? await supabaseGet("/rest/v1/user_preferences?select=reading", token: token),
            let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
            let reading = rows.first?["reading"] as? [String: Any],
            let list = reading["origins"] as? [String]
        else { return [] }
        return list
    }

    private static func fetchCloudCounts(token: String) async -> [String: Int] {
        guard
            let data = try? await supabaseGet("/rest/v1/user_library?select=status&limit=2000", token: token),
            let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return [:] }
        var map: [String: Int] = [:]
        for row in rows {
            if let status = row["status"] as? String {
                map[status, default: 0] += 1
            }
        }
        return map
    }

    static func rate(title: String, rating: Int) async -> Bool {
        guard let cookie = await cookie() else { return false }
        var request = URLRequest(url: URL(string: "\(site)/api/rate")!)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Recomikku")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["title": title, "rating": rating])
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    static func rating(title: String) async -> Int {
        guard let cookie = await cookie() else { return 0 }
        var url = URLComponents(string: "\(site)/api/rate")!
        url.queryItems = [URLQueryItem(name: "title", value: title)]
        var request = URLRequest(url: url.url!)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return 0 }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return json?["rating"] as? Int ?? 0
    }

    /// Replaces the taste chosen on Recom, using the same tables as the website.
    static func saveTaste(genres: Set<String>, styles: Set<String>, tropes: Set<String>, origins: Set<String>) async throws {
        guard
            let token = await accessToken(),
            let data = session,
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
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
        let old = try await supabaseGet("/rest/v1/user_preferences?select=reading", token: token)
        let rows = (try JSONSerialization.jsonObject(with: old)) as? [[String: Any]]
        var reading = rows?.first?["reading"] as? [String: Any] ?? [:]
        reading["origins"] = Array(origins)
        let row: [String: Any] = ["user_id": id, "onboarding_completed": true, "reading": reading]
        try await send("POST", "user_preferences?on_conflict=user_id", row)
    }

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

    /// Adds cloud titles to the app library when an installed source has an exact title match.
    @MainActor
    static func importLibrary(progress: (String) -> Void) async throws -> Int {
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
        progress(added > 0 ? "Added \(added) titles" : "Up to date")
        return added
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

// MARK: - Native Profile & Account Screen
struct RecomAccountView: View {
    @Environment(\.presentationMode) private var presentation
    @State private var creating = false
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var message: String?
    @State private var busy = false
    @State private var signedIn = RecomAccount.signedIn

    @State private var profile: RecomProfileData?
    @State private var loadingProfile = false
    @State private var localLibraryCount = 0
    @State private var localReadCount = 0
    @State private var syncing = false
    @State private var syncBanner: String?
    @State private var lastSync = RecomAccount.lastSyncText

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    if signedIn || RecomAccount.signedIn {
                        signedInBody
                    } else {
                        authBody
                    }
                }
                .padding(16)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Recom profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(signedIn || RecomAccount.signedIn ? "Done" : "Skip") {
                        presentation.wrappedValue.dismiss()
                    }
                }
            }
            .task { await loadProfile() }
        }
    }

    @ViewBuilder
    private var signedInBody: some View {
        if loadingProfile && profile == nil {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 22).fill(Color.secondary.opacity(0.18)).frame(height: 118)
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.18)).frame(height: 76)
                    }
                }
                RoundedRectangle(cornerRadius: 18).fill(Color.secondary.opacity(0.18)).frame(height: 120)
            }
            .shimmering()
        } else {
            profileHeroCard
            if let syncBanner {
                Text(syncBanner)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(gold.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            statsGrid
            if let genres = profile?.genres, !genres.isEmpty {
                tasteSummaryCard(genres)
            }
            actionsCard
        }
    }

    private var profileHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(gold.opacity(0.18)).frame(width: 56, height: 56)
                    Text(String((profile?.username ?? "R").prefix(1)).uppercased())
                        .font(.title2.bold())
                        .foregroundColor(gold)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile?.username ?? "Recom reader")
                        .font(.title3.bold())
                        .foregroundColor(.primary)
                    if let email = profile?.email, !email.isEmpty {
                        Text(email)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Text(lastSync.map { "Last synced \($0)" } ?? "Cloud sync ready")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            Button {
                runFullSync()
            } label: {
                HStack(spacing: 8) {
                    if syncing {
                        ProgressView().scaleEffect(0.85)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(syncing ? "Syncing…" : "Sync library & updates now")
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .tint(gold)
            .foregroundColor(.black)
            .disabled(syncing)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var statsGrid: some View {
        let items: [(String, String, Color)] = [
            ("Library", "\(localLibraryCount)", .blue),
            ("Read", "\(localReadCount)", .green),
            ("Cloud", "\(profile?.totalCloud ?? 0)", gold),
            ("Genres", "\(profile?.genres.count ?? 0)", .purple)
        ]
        return HStack(spacing: 10) {
            ForEach(items, id: \.0) { label, value, color in
                VStack(spacing: 4) {
                    Text(value)
                        .font(.title3.bold())
                        .foregroundColor(color)
                    Text(label)
                        .font(.caption2.weight(.medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func tasteSummaryCard(_ genres: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("YOUR TASTE")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                ForEach(genres, id: \.self) { genre in
                    Text(genre)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(gold.opacity(0.14))
                        .foregroundColor(.primary)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var actionsCard: some View {
        VStack(spacing: 0) {
            NavigationLink(destination: RecomTasteView()) {
                rowContent(icon: "sparkles", color: .purple, title: "Edit taste profile")
            }
            Divider().padding(.leading, 56)
            NavigationLink(destination: CloudLibraryView { _ in presentation.wrappedValue.dismiss() }) {
                rowContent(icon: "icloud", color: .blue, title: "Cloud library")
            }
            Divider().padding(.leading, 56)
            Link(destination: URL(string: "https://getrecom.vercel.app")!) {
                rowContent(icon: "safari", color: gold, title: "Open Recom website")
            }
            Divider().padding(.leading, 56)
            Button {
                RecomAccount.signOut()
                profile = nil
                signedIn = false
                lastSync = nil
                syncBanner = nil
            } label: {
                rowContent(icon: "rectangle.portrait.and.arrow.right", color: .red, title: "Sign out", destructive: true)
            }
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func rowContent(icon: String, color: Color, title: String, destructive: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(color)
                .frame(width: 32, height: 32)
                .background(color.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 9))
            Text(title)
                .font(.body)
                .foregroundColor(destructive ? .red : .primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var authBody: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundColor(gold)
                    .frame(width: 68, height: 68)
                    .background(gold.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                Text(creating ? "Create your Recom account" : "Sign in to Recom")
                    .font(.title2.bold())
                Text("Sync your library, reading history, and new chapter updates across Android and iOS.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 8)

            VStack(spacing: 12) {
                if creating {
                    TextField("Username", text: $username)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .padding(12)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                SecureField("Password", text: $password)
                    .padding(12)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Button {
                    Task { await submit() }
                } label: {
                    Text(creating ? "Create account" : "Sign in")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .tint(gold)
                .foregroundColor(.black)
                .disabled(busy)

                Button(creating ? "I already have an account" : "Create an account") {
                    withAnimation { creating.toggle() }
                }
                .font(.subheadline.weight(.medium))

                Divider().padding(.vertical, 4)

                NavigationLink(destination: RecomWebLogin {
                    signedIn = true
                    Task { await loadProfile() }
                }) {
                    HStack {
                        Image(systemName: "person.badge.key.fill")
                        Text("Continue with AniList")
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .foregroundColor(.primary)

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }

    @MainActor
    private func loadProfile() async {
        guard signedIn || RecomAccount.signedIn else { return }
        loadingProfile = true
        defer { loadingProfile = false }
        let stats: (Int, Int) = await CoreDataManager.shared.container.performBackgroundTask { context in
            let lib = CoreDataManager.shared.getLibraryManga(context: context)
            let read = CoreDataManager.shared.getHistory(context: context).filter(\.completed).count
            return (lib.count, read)
        }
        localLibraryCount = stats.0
        localReadCount = stats.1
        profile = await RecomAccount.profile()
        lastSync = RecomAccount.lastSyncText
    }

    private func runFullSync() {
        guard !syncing else { return }
        syncing = true
        syncBanner = nil
        Task { @MainActor in
            let pushed = await RecomAccount.forceSyncAll()
            let added = (try? await RecomAccount.importLibrary { _ in }) ?? 0
            lastSync = RecomAccount.lastSyncText
            if let pushed {
                syncBanner = "Synced \(pushed) titles (imported \(added) new)"
            } else {
                syncBanner = "Sync failed — check your connection and sign-in."
            }
            syncing = false
            await loadProfile()
        }
    }

    @MainActor
    private func submit() async {
        busy = true
        message = nil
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
            await loadProfile()
        } catch {
            message = error.localizedDescription
        }
    }
}

struct RecomRatingView: View {
    let title: String
    @State private var rating = 0
    @State private var status: String?

    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)

    var body: some View {
        if RecomAccount.signedIn {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(rating > 0 ? "Your rating: \(rating)/10" : "Rate this title")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let status {
                        Text(status)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(1...10, id: \.self) { score in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { @MainActor in
                                status = "Saving…"
                                let saved = await RecomAccount.rate(title: title, rating: score)
                                if saved {
                                    rating = score
                                    status = "Saved"
                                } else {
                                    status = "Couldn't save"
                                }
                            }
                        } label: {
                            Text("\(score)")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(rating == score ? gold : Color(.tertiarySystemFill))
                                .foregroundColor(rating == score ? .black : .primary)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .task {
                let saved = await RecomAccount.rating(title: title)
                if saved > 0 { rating = saved }
            }
        }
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
    private let gold = Color(red: 0.91, green: 0.72, blue: 0.29)
    @State private var chosen: Set<String> = []
    @State private var status: String?
    @State private var saving = false

    private func picked(_ section: Int) -> Set<String> { chosen.intersection(sections[section].1) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(sections, id: \.0) { title, options in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], spacing: 8) {
                            ForEach(options, id: \.self) { option in
                                let selected = chosen.contains(option)
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    chosen.formSymmetricDifference([option])
                                } label: {
                                    Text(names[option] ?? option)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity, minHeight: 34)
                                        .padding(.horizontal, 8)
                                        .background(selected ? gold : Color(.secondarySystemGroupedBackground))
                                        .foregroundColor(selected ? .black : .primary)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Button {
                    Task { @MainActor in
                        saving = true
                        defer { saving = false }
                        do {
                            try await RecomAccount.saveTaste(
                                genres: picked(0), styles: picked(1), tropes: picked(2), origins: picked(3)
                            )
                            status = "Saved to your Recom profile"
                        } catch {
                            status = error.localizedDescription
                        }
                    }
                } label: {
                    Text(saving ? "Saving…" : "Save taste profile")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(gold)
                .foregroundColor(.black)
                .disabled(picked(0).count < 3 || saving)
                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(16)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Your taste")
        .task {
            if let existing = await RecomAccount.profile() {
                chosen = Set(existing.genres + existing.styles + existing.tropes + existing.origins)
            }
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
                let count = await RecomAccount.syncLibrary()
                label = count.map { "Synced \($0) titles" } ?? "Sync failed"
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
