import Foundation
import ScanCore

enum PCClientError: LocalizedError {
    case wrongCode
    case server(String)
    case unexpectedStatus(Int)
    case unreachable(String)

    var errorDescription: String? {
        switch self {
        case .wrongCode:
            "Kod yanlış. PC penceresinde yazan 6 rakamı gir."
        case .server(let message):
            message
        case .unexpectedStatus(let status):
            "PC beklenmeyen bir yanıt verdi (HTTP \(status))."
        case .unreachable(let reason):
            "PC'ye ulaşılamadı: \(reason) PC'de yardımcı açık mı, telefon aynı Wi-Fi ağında mı?"
        }
    }
}

/// PC adresi ve eşleştirme kodu. Kod yalnızca yerel ağdaki yardımcıya fotoğraf göndermeye
/// yarar; başka hiçbir hesabın parolası değildir.
enum PCSettings {
    private static let addressKey = "pc.address"
    private static let codeKey = "pc.code"
    private static let qualityKey = "pc.highQuality"
    private static let cropKey = "pc.crop"

    static var address: String {
        get { UserDefaults.standard.string(forKey: addressKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: addressKey) }
    }

    static var code: String {
        get { UserDefaults.standard.string(forKey: codeKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: codeKey) }
    }

    static var highQuality: Bool {
        get { UserDefaults.standard.bool(forKey: qualityKey) }
        set { UserDefaults.standard.set(newValue, forKey: qualityKey) }
    }

    /// Hiç ayarlanmadıysa açık: nesne işaretçi kâğıdının üstünde durur, masa kesilir.
    static var cropToSheet: Bool {
        get { UserDefaults.standard.object(forKey: cropKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: cropKey) }
    }
}

/// PC yardımcısı (pc/tarayici_pc.py) ile HTTP konuşması. Her istek eşleştirme kodunu başlıkta taşır.
struct PCClient: Sendable {
    let endpoint: PCEndpoint
    let code: String
    private let session: URLSession

    init(endpoint: PCEndpoint, code: String) {
        self.endpoint = endpoint
        self.code = code
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 900
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    private func makeRequest(_ method: String, _ path: String, contentType: String? = nil) throws -> URLRequest {
        guard let url = endpoint.url(path) else {
            throw PCClientError.unreachable("Adres geçersiz.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(code, forHTTPHeaderField: "X-Tarayici-Code")
        if let contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func check(_ data: Data, _ response: URLResponse) throws -> Data {
        guard let http = response as? HTTPURLResponse else {
            throw PCClientError.unexpectedStatus(0)
        }
        if (200..<300).contains(http.statusCode) {
            return data
        }
        if http.statusCode == 401 {
            throw PCClientError.wrongCode
        }
        if let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let message = object["error"] as? String, !message.isEmpty {
            throw PCClientError.server(message)
        }
        throw PCClientError.unexpectedStatus(http.statusCode)
    }

    /// Ağ hatalarını okunur hale getirir; iptali `CancellationError` olarak geçirir.
    private func perform(_ work: () async throws -> (Data, URLResponse)) async throws -> Data {
        do {
            let (data, response) = try await work()
            return try check(data, response)
        } catch let error as PCClientError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw PCClientError.unreachable(error.localizedDescription)
        }
    }

    private func jsonObject(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    /// Bağlantı ve kod denemesi; PC'nin adını döndürür.
    func ping() async throws -> String {
        let request = try makeRequest("GET", "/ping")
        let data = try await perform { try await session.data(for: request) }
        return jsonObject(data)["name"] as? String ?? ""
    }

    /// Yeni iş açar; iş kimliğini döndürür.
    func createJob(_ job: PCJobRequest) async throws -> String {
        let request = try makeRequest("POST", "/jobs", contentType: "application/json")
        let body = try JSONEncoder().encode(job)
        let data = try await perform { try await session.upload(for: request, from: body) }
        // Kimlik URL yoluna girer: yalnızca onaltılık karakter kabul edilir.
        guard let id = jsonObject(data)["id"] as? String, !id.isEmpty, id.count <= 64,
              id.allSatisfy({ $0.isASCII && $0.isHexDigit })
        else {
            throw PCClientError.server("PC geçerli bir iş kimliği vermedi.")
        }
        return id
    }

    func uploadPhoto(jobID: String, name: String, file: URL) async throws {
        let request = try makeRequest("PUT", "/jobs/\(jobID)/photos/\(name)", contentType: "image/jpeg")
        _ = try await perform { try await session.upload(for: request, fromFile: file) }
    }

    func uploadPhoto(jobID: String, name: String, data: Data) async throws {
        let request = try makeRequest("PUT", "/jobs/\(jobID)/photos/\(name)", contentType: "image/jpeg")
        _ = try await perform { try await session.upload(for: request, from: data) }
    }

    func start(jobID: String) async throws {
        let request = try makeRequest("POST", "/jobs/\(jobID)/start")
        _ = try await perform { try await session.upload(for: request, from: Data()) }
    }

    func status(jobID: String) async throws -> PCJobStatus {
        let request = try makeRequest("GET", "/jobs/\(jobID)")
        let data = try await perform { try await session.data(for: request) }
        do {
            return try JSONDecoder().decode(PCJobStatus.self, from: data)
        } catch {
            throw PCClientError.server("PC'nin durum yanıtı okunamadı.")
        }
    }

    /// Sadeleştirilmiş önizleme modelini (OBJ) indirip `destination`'a yazar.
    func downloadModel(jobID: String, to destination: URL) async throws {
        let request = try makeRequest("GET", "/jobs/\(jobID)/model")
        let data = try await perform { try await session.data(for: request) }
        guard !data.isEmpty else {
            throw PCClientError.server("PC boş bir model gönderdi.")
        }
        try data.write(to: destination, options: .atomic)
    }

    /// PC'deki hesabı durdurur; hata olursa sessizce geçilir (iş zaten bitmiş olabilir).
    func cancel(jobID: String) async {
        guard let request = try? makeRequest("POST", "/jobs/\(jobID)/cancel") else { return }
        _ = try? await perform { try await session.upload(for: request, from: Data()) }
    }
}
