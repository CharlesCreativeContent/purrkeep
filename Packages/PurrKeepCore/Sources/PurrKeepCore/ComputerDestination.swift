#if canImport(Security)
import CryptoKit
import Foundation
import Security

/// Backs up to a computer running the PurrKeep helper, over TLS on the local network.
public final class ComputerDestination: BackupDestination {
    public let id: String
    public let name: String
    private let client: HelperClient

    private struct Info: Decodable { let id: String; let freeBytes: Int64? }
    private struct Stat: Decodable { let size: Int64 }

    /// Tries every address the helper listed and settles on the first one that answers.
    public init(pairing: Pairing) throws {
        name = pairing.name
        let lock = NSLock()
        let answered = DispatchSemaphore(value: 0)
        var winner: (HelperClient, Info)?
        var failure: Error?
        for host in pairing.hosts {
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result {
                    let client = try HelperClient(host: host, pairing: pairing)
                    return (client, try client.json(Info.self, "GET", "/v1/info", timeout: 5))
                }
                lock.withLock {
                    switch result {
                    case .success(let value): if winner == nil { winner = value }
                    case .failure(let error): failure = error
                    }
                }
                answered.signal()
            }
        }
        for _ in pairing.hosts {
            answered.wait()
            if lock.withLock({ winner != nil }) { break }
        }
        guard let (client, info) = lock.withLock({ winner }) else {
            throw lock.withLock { failure } ?? BackupError.unavailable("Can't reach \(pairing.name).")
        }
        self.client = client
        id = info.id
    }

    public func freeBytes() throws -> Int64? {
        try client.json(Info.self, "GET", "/v1/info").freeBytes
    }

    public func size(ofFileAt path: String) throws -> Int64? {
        let (status, data) = try client.send("GET", "/v1/files", query: ["path": path])
        if status == 404 { return nil }
        return try client.decode(Stat.self, status, data).size
    }

    public func makeWriter(path: String, createdAt: Date?) throws -> any BackupWriter {
        try ComputerWriter(client: client, path: path, createdAt: createdAt)
    }
}

private final class ComputerWriter: BackupWriter {
    private struct Upload: Decodable { let id: String }
    private static let chunkSize = 4 << 20

    private let client: HelperClient
    private let upload: String
    private var buffer = Data()
    private var sent: Int64 = 0
    private var hasher = SHA256()
    private var finished = false

    init(client: HelperClient, path: String, createdAt: Date?) throws {
        self.client = client
        var query = ["path": path]
        if let createdAt { query["modified"] = String(Int64(createdAt.timeIntervalSince1970)) }
        upload = try client.json(Upload.self, "POST", "/v1/uploads", query: query).id
    }

    deinit { cancel() }

    func append(_ data: Data) throws {
        buffer.append(data)
        hasher.update(data: data)
        if buffer.count >= Self.chunkSize { try sendBuffer() }
    }

    func finish() throws -> BackedUpFile {
        if !buffer.isEmpty { try sendBuffer() }
        guard sent > 0 else { throw BackupError.empty }
        let sha = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        // The helper reads the whole file back before answering, which takes a while for long videos.
        let file = try client.json(BackedUpFile.self, "POST", "/v1/uploads/\(upload)/finish",
                                   query: ["sha256": sha], timeout: 1800)
        guard file.sha256 == sha, file.size == sent else { throw BackupError.verificationFailed }
        finished = true
        return file
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        _ = try? client.send("DELETE", "/v1/uploads/\(upload)", timeout: 5)
    }

    private func sendBuffer() throws {
        let (status, data) = try client.send("PUT", "/v1/uploads/\(upload)", query: ["offset": String(sent)], body: buffer)
        try client.check(status, data)
        sent += Int64(buffer.count)
        buffer.removeAll(keepingCapacity: true)
    }
}

/// A small blocking HTTPS client that only trusts the certificate from the QR code.
private final class HelperClient: @unchecked Sendable {
    private let base: URLComponents
    private let pairing: Pairing
    private var session: URLSession!

    init(host: String, pairing: Pairing) throws {
        var base = URLComponents()
        base.scheme = "https"
        base.host = host
        base.port = pairing.port
        guard base.url != nil else { throw BackupError.unavailable("Bad address for \(pairing.name).") }
        self.base = base
        self.pairing = pairing
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["Authorization": "Bearer \(pairing.token)"]
        config.waitsForConnectivity = false
        config.timeoutIntervalForResource = 3600
        config.connectionProxyDictionary = [:]
        // The session keeps its delegate alive until it's invalidated, so hand it a separate object.
        session = URLSession(configuration: config, delegate: PinnedTrust(fingerprint: pairing.fingerprint), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
              timeout: TimeInterval = 60) throws -> (Int, Data) {
        var components = base
        components.path = path
        if !query.isEmpty { components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        // URLComponents leaves "+" alone, but the helper would read it as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        var request = URLRequest(url: components.url!, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body

        let done = DispatchSemaphore(value: 0)
        var result: (Int, Data)?
        session.dataTask(with: request) { data, response, _ in
            if let response = response as? HTTPURLResponse { result = (response.statusCode, data ?? Data()) }
            done.signal()
        }.resume()
        done.wait()
        guard let result else {
            throw BackupError.unavailable("Can't reach \(pairing.name). Check that the PurrKeep helper is running and that both are on the same Wi-Fi.")
        }
        return result
    }

    func json<T: Decodable>(_ type: T.Type, _ method: String, _ path: String, query: [String: String] = [:],
                            timeout: TimeInterval = 60) throws -> T {
        let (status, data) = try send(method, path, query: query, timeout: timeout)
        return try decode(type, status, data)
    }

    func decode<T: Decodable>(_ type: T.Type, _ status: Int, _ data: Data) throws -> T {
        try check(status, data)
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            throw BackupError.unavailable("\(pairing.name) sent an answer PurrKeep doesn't understand.")
        }
        return value
    }

    func check(_ status: Int, _ data: Data) throws {
        switch status {
        case 200..<300: return
        case 401: throw BackupError.unavailable("\(pairing.name) no longer recognises this iPhone. Scan its QR code again.")
        case 413: throw BackupError.fileTooLarge
        case 422: throw BackupError.verificationFailed
        case 507: throw BackupError.outOfSpace
        default: throw BackupError.unavailable("\(pairing.name) couldn't save the file: \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
    }
}

private final class PinnedTrust: NSObject, URLSessionDelegate {
    private let fingerprint: String
    init(fingerprint: String) { self.fingerprint = fingerprint }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return completionHandler(.cancelAuthenticationChallenge, nil) }
        let hash = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        if hash == fingerprint {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}
#endif
