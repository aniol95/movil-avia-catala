import Foundation
import os

/// The HTTP calls of photo sync: Storage S1-S4 and REST R1-R6. Its own ephemeral session
/// (nothing in URLCache), redirects refused, the key only in headers and never in a log.
/// Holds no state, so calls may run in parallel (album thumbnails next to the outbox).
final class PhotoCloud: Sendable {
    let base: URL
    private let key: String
    private let session: URLSession

    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "familia", category: "FamiliaPhotos")

    /// nil when the address is not https (or local http in a local build). `session` is only
    /// replaced by the unit tests, which answer S2 from a stub instead of the network.
    init?(baseURL: String, key: String, session: URLSession = PhotoCloud.defaultSession) {
        guard !key.isEmpty, let url = URL(string: baseURL), PhotoRules.isAllowedBase(url) else { return nil }
        base = url
        self.key = key
        self.session = session
    }

    struct Answer: Sendable {
        var status: Int
        var body: Data?
        var serverDate: Date?
        var headers: [String: String]
        /// The body passed the byte cap and the Content-Encoding rule.
        var contentOk: Bool = true

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    // MARK: Storage

    func upload(_ path: String, jpeg: Data) async -> (PhotoRules.StorageResult, Date?) {
        var req = request("storage/v1/object/\(PhotoRules.bucket)/\(path)", method: "POST")
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("false", forHTTPHeaderField: "x-upsert")
        req.httpBody = jpeg
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyStorage(status: a.status, body: a.body)
        Self.log.info("S1 \(PhotoRules.logId(path), privacy: .public) \(a.status) \(result.rawValue, privacy: .public)")
        return (result, a.serverDate)
    }

    enum Download: Sendable {
        case ok(Data)
        /// Too big, compressed or not a picture: never retried for this path.
        case rejected
        case failed(PhotoRules.StorageResult)
    }

    /// S2. Streams the body and stops at MAX_FILE_BYTES + 1, whatever Content-Length says.
    func download(_ path: String) async -> Download {
        var req = request("storage/v1/object/authenticated/\(PhotoRules.bucket)/\(path)", method: "GET")
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let a = await perform(req, cap: PhotoRules.maxFileBytes, checkEncoding: true)
        let tag = "S2 \(PhotoRules.logId(path)) \(a.status)"
        guard (200..<300).contains(a.status) else {
            let result = PhotoRules.classifyStorage(status: a.status, body: a.body)
            Self.log.info("\(tag, privacy: .public) \(result.rawValue, privacy: .public)")
            return .failed(result)
        }
        guard a.contentOk, let body = a.body, PhotoEncoder.isAcceptableDownload(body) else {
            Self.log.info("\(tag, privacy: .public) rejected")
            return .rejected
        }
        return .ok(body)
    }

    /// S3. NoSuchKey (already gone) counts as done; an S3 refusal is silent for the caller.
    func deleteObject(_ path: String) async -> PhotoRules.StorageResult {
        let req = request("storage/v1/object/\(PhotoRules.bucket)/\(path)", method: "DELETE")
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyStorage(status: a.status, body: a.body)
        Self.log.info("S3 \(PhotoRules.logId(path), privacy: .public) \(a.status) \(result.rawValue, privacy: .public)")
        return result == .notFound ? .ok : result
    }

    /// S4 for one folder. nil on any failure; entries without an id (folders) are skipped.
    func list(elderId: String, kind: PhotoKind) async -> (objects: [PhotoRules.ListedObject], serverDate: Date?)? {
        var req = request("storage/v1/object/list/\(PhotoRules.bucket)", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let prefix = "\(elderId)/\(kind.rawValue)"
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "prefix": prefix, "limit": 1000, "offset": 0,
            "sortBy": ["column": "name", "order": "asc"]
        ] as [String: Any])
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        guard (200..<300).contains(a.status), let body = a.body,
              let rows = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else {
            Self.log.info("S4 \(kind.rawValue, privacy: .public) \(a.status) failed")
            return nil
        }
        let objects = rows.compactMap { row -> PhotoRules.ListedObject? in
            guard row["id"] is String, let name = row["name"] as? String else { return nil }
            return PhotoRules.ListedObject(path: "\(prefix)/\(name)",
                                           createdAt: PhotoRules.parseTimestamp(row["created_at"] as? String))
        }
        return (objects, a.serverDate)
    }

    // MARK: REST

    /// R1: link (or clear, with nil) the face or box of one row.
    func link(_ kind: PhotoKind, rowId: String, elderId: String, path: String?) async -> (PhotoRules.RestResult, Date?) {
        let (table, column) = kind == .contacts ? ("elder_contacts", "photo_url") : ("elder_reminders", "pillbox_photo_url")
        var req = request("rest/v1/\(table)?id=eq.\(Self.q(rowId))&elder_id=eq.\(Self.q(elderId))&select=id", method: "PATCH")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("return=representation", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [column: path.map { $0 as Any } ?? NSNull()])
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyRest(status: a.status, body: a.body, expectRows: true)
        Self.log.info("R1 \(kind.rawValue, privacy: .public) \(PhotoRules.logId(path ?? ""), privacy: .public) \(a.status) \(result.rawValue, privacy: .public)")
        return (result, a.serverDate)
    }

    /// R2: the album row of an uploaded file. Never sends object_path or created_at.
    func addAlbumRow(id: String, elderId: String, sender: String) async -> PhotoRules.RestResult {
        var req = request("rest/v1/elder_photos?on_conflict=id", method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("resolution=ignore-duplicates,return=minimal", forHTTPHeaderField: "Prefer")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["id": id, "elder_id": elderId, "sender_name": sender])
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyRest(status: a.status, body: a.body)
        Self.log.info("R2 \(String(id.prefix(8)), privacy: .public) \(a.status) \(result.rawValue, privacy: .public)")
        return result
    }

    /// R2-check, first half: is this album row there?
    func albumRowExists(id: String) async -> Bool? {
        let a = await perform(request("rest/v1/elder_photos?id=eq.\(Self.q(id))&select=id", method: "GET"),
                              cap: PhotoRules.maxJsonBytes)
        guard (200..<300).contains(a.status), let body = a.body,
              let rows = (try? JSONSerialization.jsonObject(with: body)) as? [Any] else { return nil }
        return !rows.isEmpty
    }

    /// R5 shape: how many album rows the elder has.
    func albumRowCount(elderId: String) async -> (PhotoRules.RestResult, Int?) {
        var req = request("rest/v1/elder_photos?elder_id=eq.\(Self.q(elderId))&select=id&order=created_at.desc&limit=1",
                          method: "GET")
        req.setValue("count=exact", forHTTPHeaderField: "Prefer")
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyRest(status: a.status, body: a.body)
        return (result, result == .ok ? PhotoRules.contentRangeTotal(a.header("Content-Range")) : nil)
    }

    /// R3.
    func removeAlbumRow(id: String) async -> PhotoRules.RestResult {
        var req = request("rest/v1/elder_photos?id=eq.\(Self.q(id))", method: "DELETE")
        req.setValue("return=minimal", forHTTPHeaderField: "Prefer")
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyRest(status: a.status, body: a.body)
        Self.log.info("R3 \(String(id.prefix(8)), privacy: .public) \(a.status) \(result.rawValue, privacy: .public)")
        return result
    }

    struct AlbumRow: Identifiable, Equatable, Sendable {
        var id: String
        var sender: String
        var createdAt: Date?
    }

    /// R4: newest first, at most CAP_ALBUM_ROWS.
    func album(elderId: String) async -> (PhotoRules.RestResult, [AlbumRow]) {
        let req = request("rest/v1/elder_photos?elder_id=eq.\(Self.q(elderId))&select=id,sender_name,created_at"
                          + "&order=created_at.desc&limit=\(PhotoRules.capAlbumRows)", method: "GET")
        let a = await perform(req, cap: PhotoRules.maxJsonBytes)
        let result = PhotoRules.classifyRest(status: a.status, body: a.body)
        guard result == .ok, let body = a.body,
              let rows = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else {
            return (result == .ok ? .offline : result, [])
        }
        let list = rows.compactMap { row -> AlbumRow? in
            guard let id = row["id"] as? String, PhotoRules.isValidUUID(id) else { return nil }
            return AlbumRow(id: id, sender: PhotoRules.cleanSender(PhotoRules.cloudValue(row["sender_name"])),
                            createdAt: PhotoRules.parseTimestamp(row["created_at"] as? String))
        }
        return (.ok, list)
    }

    /// R6: every path this elder's rows point to. nil if any read fails (the sweep then stops).
    func references(elderId: String) async -> Set<String>? {
        let e = Self.q(elderId)
        let reads: [(String, String)] = [
            ("rest/v1/elder_contacts?elder_id=eq.\(e)&select=id,photo_url", "photo_url"),
            ("rest/v1/elder_reminders?elder_id=eq.\(e)&select=id,pillbox_photo_url", "pillbox_photo_url"),
            ("rest/v1/elder_photos?elder_id=eq.\(e)&select=id", "")
        ]
        var refs = Set<String>()
        for (path, column) in reads {
            let a = await perform(request(path, method: "GET"), cap: PhotoRules.maxJsonBytes)
            guard (200..<300).contains(a.status), let body = a.body,
                  let rows = (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] else { return nil }
            for row in rows {
                if column.isEmpty {
                    if let id = row["id"] as? String { refs.insert("\(elderId)/album/\(id).jpg") }
                } else {
                    let v = PhotoRules.cloudValue(row[column])
                    if !v.isEmpty { refs.insert(v) }
                }
            }
        }
        return refs
    }

    // MARK: Plumbing

    /// Values in a filter: elder ids and uuids only use [A-Za-z0-9_-], anything else is encoded.
    private static func q(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? ""
    }

    private func request(_ path: String, method: String) -> URLRequest {
        var root = base.absoluteString
        while root.hasSuffix("/") { root.removeLast() }
        // Every part of `path` is built here from checked values, so the URL always parses.
        var req = URLRequest(url: URL(string: "\(root)/\(path)")!,
                             cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                             timeoutInterval: PhotoRules.readTimeout)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: "apikey")
        if PhotoRules.usesBearer(key) { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return req
    }

    /// Streams the answer and stops at `cap + 1` bytes. With `checkEncoding`, a Content-Encoding
    /// other than identity is refused before reading (URLSession would inflate it silently).
    private func perform(_ req: URLRequest, cap: Int, checkEncoding: Bool = false) async -> Answer {
        do {
            let (bytes, response) = try await session.bytes(for: req)
            guard let http = response as? HTTPURLResponse else { return Answer(status: 0, body: nil, headers: [:]) }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let k = k as? String, let v = v as? String { headers[k] = v }
            }
            var answer = Answer(status: http.statusCode, body: nil,
                                serverDate: PhotoRules.parseHttpDate(http.value(forHTTPHeaderField: "Date")),
                                headers: headers)
            if checkEncoding, !PhotoRules.acceptsContentEncoding(http.value(forHTTPHeaderField: "Content-Encoding")) {
                bytes.task.cancel()
                answer.contentOk = false
                return answer
            }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > cap {
                    bytes.task.cancel()
                    answer.contentOk = false
                    return answer
                }
            }
            answer.body = body
            return answer
        } catch {
            // Never log the error: its URL holds the elder id.
            return Answer(status: 0, body: nil, headers: [:])
        }
    }

    private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = PhotoRules.readTimeout
        config.timeoutIntervalForResource = 3 * PhotoRules.readTimeout
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: RedirectRefuser(), delegateQueue: nil)
    }()
}
