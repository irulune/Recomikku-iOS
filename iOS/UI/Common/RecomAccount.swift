import SwiftUI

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

    var body: some View {
        NavigationView {
            Form {
                if RecomAccount.signedIn {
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
                    if let message { Text(message) }
                }
            }
            .navigationTitle("Recom account")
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
            presentation.wrappedValue.dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}

extension RecomAccount {
    /// Sends finished chapters to the Recom library. Incognito reading is not sent.
    static func sync(sourceId: String, mangaId: String, chapters: [AidokuRunner.Chapter]) async {
        let numbers = chapters.compactMap { $0.chapterNumber.map(Double.init) }.filter { $0 >= 0 }
        guard
            !UserDefaults.standard.bool(forKey: "General.incognitoMode"),
            let latest = numbers.max(),
            let cookie = await cookie()
        else { return }
        let title = await CoreDataManager.shared.container.performBackgroundTask { context in
            CoreDataManager.shared.getManga(sourceId: sourceId, mangaId: mangaId, context: context)?.title
        }
        guard let title else { return }
        let item: [String: Any] = [
            "title": title,
            "chapter": Int(latest),
            "done": false,
            "chapters": numbers.map { ["number": $0, "finished": true, "page": 0] as [String: Any] }
        ]
        var request = URLRequest(url: URL(string: "https://getrecom.vercel.app/api/sync")!)
        request.httpMethod = "POST"
        request.setValue("1", forHTTPHeaderField: "X-Recomikku")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["items": [item]])
        _ = try? await URLSession.shared.data(for: request)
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
        }
    }
}
