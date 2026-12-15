import AppKit
import Foundation

enum EInkAIStyle: String, CaseIterable, Identifiable {
    case boldIcon = "bold_icon"
    case minimalBadge = "minimal_badge"
    case retroPoster = "retro_poster"
    case pixelArt = "pixel_art"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .boldIcon: return "Bold Icon"
        case .minimalBadge: return "Minimal Badge"
        case .retroPoster: return "Retro Poster"
        case .pixelArt: return "Pixel Art"
        }
    }
}

enum EInkAIModel: String, CaseIterable, Identifiable {
    case flare = "gpt-image-2.6-flare"
    case sunburst = "gpt-image-2.6-sunburst"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flare: return "2.6 Flare (Fast)"
        case .sunburst: return "2.6 Sunburst (Detailed)"
        }
    }
}

enum EInkAIError: LocalizedError {
    case missingEndpoint
    case emptyPrompt
    case rateLimited(retryAfterSeconds: Int, message: String)
    case quotaUnavailable(String)
    case serverError(Int, String)
    case invalidImagePayload
    case networkFailure(String)

    var errorDescription: String? {
        switch self {
        case .missingEndpoint:
            return "Configure your Cloudflare Worker URL first (workers/eink-ai-proxy)."
        case .emptyPrompt:
            return "Describe the image you want to generate."
        case .rateLimited(let seconds, let msg):
            return "\(msg) (retry in \(seconds)s)"
        case .quotaUnavailable(let msg):
            return "Upstream image quota temporarily unavailable: \(msg)"
        case .serverError(let code, let msg):
            return "Worker returned HTTP \(code): \(msg)"
        case .invalidImagePayload:
            return "Worker responded without a valid PNG image."
        case .networkFailure(let msg):
            return "Network error: \(msg)"
        }
    }
}

struct EInkAIGenerationResult {
    let image: NSImage
    let model: String
    let remainingInWindow: Int?
}

/// Calls the Cloudflare Worker proxy (`POST /v1/generate-eink`) which holds upstream credentials
/// and enforces strict 1 request / minute / IP rate limiting. Never stores API keys in the Mac app.
enum WallpaperAIClient {
    static let endpointDefaultsKey = "einkAIWorkerURL"
    static let defaultEndpoint = "https://micpro-eink-ai-proxy.yigit35.workers.dev"

    static var configuredEndpoint: String {
        let saved = UserDefaults.standard.string(forKey: endpointDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return saved.isEmpty ? defaultEndpoint : saved
    }

    static func generate(
        endpoint: String,
        prompt: String,
        style: EInkAIStyle,
        model: EInkAIModel,
        transparentBackground: Bool = true
    ) async throws -> EInkAIGenerationResult {
        let trimmedEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEndpoint.isEmpty, let baseURL = URL(string: trimmedEndpoint) else {
            throw EInkAIError.missingEndpoint
        }
        let cleanPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPrompt.isEmpty else {
            throw EInkAIError.emptyPrompt
        }

        let targetURL: URL
        if baseURL.path.hasSuffix("/generate-eink") {
            targetURL = baseURL
        } else {
            targetURL = baseURL.appendingPathComponent("v1/generate-eink")
        }

        var request = URLRequest(url: targetURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MicProStudio/\(AppVersion.version)", forHTTPHeaderField: "User-Agent")

        let body: [String: Any] = [
            "prompt": cleanPrompt,
            "style": style.rawValue,
            "model": model.rawValue,
            "transparent": transparentBackground,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw EInkAIError.networkFailure(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw EInkAIError.networkFailure("Invalid HTTP response")
        }

        let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 60
        let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining").flatMap(Int.init)

        if http.statusCode == 429 {
            let errMsg = extractErrorMessage(from: data) ?? "Rate limit reached (1 image per minute per IP)"
            throw EInkAIError.rateLimited(retryAfterSeconds: max(1, retryAfter), message: errMsg)
        }
        if http.statusCode == 503 {
            let errMsg = extractErrorMessage(from: data) ?? "Upstream image quota exhausted or auth unavailable"
            throw EInkAIError.quotaUnavailable(errMsg)
        }
        guard (200..<300).contains(http.statusCode) else {
            let errMsg = extractErrorMessage(from: data) ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw EInkAIError.serverError(http.statusCode, errMsg)
        }

        // Accept either raw image/png bytes OR JSON { b64_json, model }
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let pngBytes: Data
        var resolvedModel = model.rawValue
        if contentType.contains("image/png") {
            pngBytes = data
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let m = obj["model"] as? String { resolvedModel = m }
            let b64 = (obj["b64_json"] as? String)
                ?? ((obj["data"] as? [[String: Any]])?.first?["b64_json"] as? String)
            guard let b64, let decoded = Data(base64Encoded: b64) else {
                throw EInkAIError.invalidImagePayload
            }
            pngBytes = decoded
        } else {
            throw EInkAIError.invalidImagePayload
        }

        guard let image = NSImage(data: pngBytes), image.size.width > 0, image.size.height > 0 else {
            throw EInkAIError.invalidImagePayload
        }
        return EInkAIGenerationResult(image: image, model: resolvedModel, remainingInWindow: remaining)
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let msg = obj["error"] as? String, !msg.isEmpty { return msg }
            if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
            if let detail = obj["detail"] as? String, !detail.isEmpty { return detail }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(180))
        }
        return nil
    }
}
