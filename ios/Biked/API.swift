import Foundation
import Security
import SwiftUI

enum APIError: LocalizedError {
    case response(Int, String), address, storage
    var errorDescription: String? {
        switch self {
        case .response(let status, let code):
            let messages = ["LOGIN_TAKEN": "Этот логин уже занят.", "INVALID_CREDENTIALS": "Проверьте логин и пароль.", "INVALID_FIELDS": "Проверьте заполненные поля.", "INVALID_SESSION": "Сессия истекла. Войдите снова.", "ROUTING_UNAVAILABLE": "Сервис маршрутов недоступен.", "MEDIA_FORBIDDEN": "Файл недоступен для этой операции."]
            return messages[code] ?? "Сервер вернул ошибку \(status) (\(code))."
        case .address: return "Проверьте адрес сервера Biked."
        case .storage: return "Не удалось обновить связку ключей."
        }
    }
}
struct Session: Codable, Equatable { let user_id: UUID; let token: String; let expires_at: String }
struct Entry: Decodable, Identifiable {
    let fields: [String: Value]
    init(from decoder: Decoder) throws { fields = try decoder.singleValueContainer().decode([String:Value].self) }
    var id: String { text("id") ?? text("object_id") ?? text("user_id") ?? "" }
    func text(_ key: String) -> String? { fields[key]?.string }
    func number(_ key: String) -> Double { fields[key]?.number ?? 0 }
    func flag(_ key: String) -> Bool { fields[key] == .bool(true) }
    func strings(_ key: String) -> [String] { fields[key]?.array.compactMap(\.string) ?? [] }
}
enum Value: Codable, Equatable {
    case string(String), number(Double), bool(Bool), array([Value]), object([String:Value]), null
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let x = try? c.decode(Bool.self) { self = .bool(x) }
        else if let x = try? c.decode(Double.self) { self = .number(x) }
        else if let x = try? c.decode(String.self) { self = .string(x) }
        else if let x = try? c.decode([Value].self) { self = .array(x) }
        else { self = .object(try c.decode([String:Value].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .null: try c.encodeNil(); case .string(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .number(let v): try c.encode(v); case .array(let v): try c.encode(v); case .object(let v): try c.encode(v) }
    }
    var string: String? { if case .string(let s) = self { return s }; return nil }
    var number: Double? { if case .number(let v) = self { return v }; return nil }
    var array: [Self] { if case .array(let a) = self { return a }; return [] }
    subscript(_ k: String) -> Self? { if case .object(let d) = self { return d[k] }; return nil }
}
struct Page: Decodable { let items: [Entry]; let next_cursor: String? }
enum Vault {
    private static let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
        kSecAttrService as String:"Biked.Session", kSecAttrAccount as String:"current"]
    static func read() -> Session? {
        var q = query; q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let d = item as? Data else { return nil }
        return try? JSONDecoder().decode(Session.self, from: d)
    }
    static func set(_ value: Session?) throws {
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError.storage }
            return
        }
        let attrs: [String:Any] = [kSecValueData as String:try JSONEncoder().encode(value),
            kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(attrs) { $1 } as CFDictionary,nil) == errSecSuccess else { throw APIError.storage }
        } else if result != errSecSuccess { throw APIError.storage }
    }
}
@MainActor final class API: ObservableObject {
    @Published private(set) var session = Vault.read()
    @Published var issue: String?
    let base = Bundle.main.object(forInfoDictionaryKey:"BikedAPIURL") as? String ?? ""
    func data(_ path: String, _ method: String = "GET", bytes: Data? = nil, query: [String:String] = [:]) async throws -> Data {
        guard var url = URLComponents(string: base + path), url.host != nil else { throw APIError.address }
        if !query.isEmpty { url.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name:$0.key,value:$0.value) } }
        guard let target = url.url else { throw APIError.address }
        var req = URLRequest(url:target); req.httpMethod = method; req.httpBody = bytes; req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let initial = session
        if let token = initial?.token { req.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        let (data,response) = try await URLSession.shared.data(for:req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode([String:String].self,from:data))?["code"] ?? "HTTP_ERROR"
            if http.statusCode == 401, code == "INVALID_SESSION", session == initial { try Vault.set(nil); session = nil }
            throw APIError.response(http.statusCode,code)
        }
        return data
    }
    func entry(_ path: String,_ method: String = "GET",_ body: [String:Any]? = nil) async throws -> Entry {
        let bytes = try body.map { try JSONSerialization.data(withJSONObject:$0) }
        return try await JSONDecoder().decode(Entry.self, from:data(path,method,bytes:bytes))
    }
    func page(_ path: String, _ query: [String:String] = [:]) async throws -> Page {
        try await JSONDecoder().decode(Page.self,from:data(path,query:query))
    }
    func authenticate(_ login: String,_ password: String,register: Bool) async throws {
        let body = try JSONEncoder().encode(["login":login,"password":password])
        let updated = try await JSONDecoder().decode(Session.self,from:data(register ? "/auth/register" : "/auth/sessions","POST",bytes:body))
        try Vault.set(updated); session = updated
    }
    func logout() async throws { _ = try await data("/auth/sessions/current","DELETE"); try Vault.set(nil); session = nil }
    func upload(file: URL, mime: String, purpose: String) async throws -> String {
        let size = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        let ticket = try await entry("/uploads","POST",["content_type":mime,"purpose":purpose,"size_bytes":size])
        guard let id = ticket.text("file_id"), let raw = ticket.text("put_url"), let url = URL(string:raw) else { throw URLError(.cannotParseResponse) }
        var req = URLRequest(url:url); req.httpMethod = "PUT"; req.setValue(mime,forHTTPHeaderField:"Content-Type")
        let (_,res) = try await URLSession.shared.upload(for:req,fromFile:file)
        guard let http = res as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw URLError(.cannotWriteToFile) }
        _ = try await data("/uploads/"+id+"/completion","PUT")
        return id
    }
    func perform(_ action: () async throws -> Void) async {
        do { try await action() } catch is CancellationError {} catch let e as URLError where e.code == .cancelled {} catch { issue = error.localizedDescription }
    }
}
