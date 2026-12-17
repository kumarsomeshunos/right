import AppKit
import Foundation
import ScreenCaptureKit

/// Captures the screen and asks a model to answer whatever question is on it.
///
/// Separate from the Realtime session: that one takes audio over a websocket and cannot accept
/// images. This is a one-shot HTTPS call to the Responses API.
///
/// Requires Screen Recording permission — unavoidable, since capturing the screen is the feature.
/// The overlay itself never appears in the shot: `sharingType = .none` excludes it from every
/// capture path, this one included, so the model never sees its own previous answer.
enum ScreenshotAnswer {

    enum Failure: LocalizedError {
        case noDisplay
        case captureFailed(String)
        case encodingFailed
        case http(Int, String)
        case malformedResponse

        var errorDescription: String? {
            switch self {
            case .noDisplay: return "No display to capture."
            case .captureFailed(let why):
                return "Screen capture failed: \(why). Grant Screen Recording in System Settings › Privacy & Security."
            case .encodingFailed: return "Could not encode the screenshot."
            case .http(let code, let body): return "OpenAI returned \(code): \(body)"
            case .malformedResponse: return "Could not read the model's reply."
            }
        }
    }

    /// Captures the main display as JPEG.
    static func capture() async throws -> Data {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw Failure.captureFailed(error.localizedDescription)
        }

        guard let display = content.displays.first else { throw Failure.noDisplay }

        // Excluding our own app as well as relying on sharingType: belt and braces, so a future
        // change to the panel cannot start feeding the overlay back into the model.
        let ownBundleID = Bundle.main.bundleIdentifier
        let ownApps = content.applications.filter { $0.bundleIdentifier == ownBundleID }
        let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])

        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = false

        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: configuration)
        } catch {
            throw Failure.captureFailed(error.localizedDescription)
        }

        // JPEG at moderate quality: a lossless screen is several megabytes, and the model reads
        // text fine at this level.
        let rep = NSBitmapImageRep(cgImage: image)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.6]) else {
            throw Failure.encodingFailed
        }
        return jpeg
    }

    /// Sends the screenshot to the Responses API and returns the model's answer.
    static func ask(
        about jpeg: Data, apiKey: String, model: String, prompt: String
    ) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 90

        let body: [String: Any] = [
            "model": model,
            // Responses are stored for 30 days by default. This app sends screenshots of the
            // owner's screen; there is no reason to leave them sitting on OpenAI's side.
            "store": false,
            "input": [[
                "role": "user",
                "content": [
                    ["type": "input_text", "text": prompt],
                    ["type": "input_image",
                     "image_url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())",
                     // "original", not "high": on detail:"high" the GPT-5.6 models downscale to
                     // 2048x2048, and this Mac captures 2940x1912 — small on-screen text would be
                     // shrunk before the model ever read it. OpenAI's vision guide: 'For tasks
                     // that require fine visual detail or precise coordinates, such as optical
                     // character recognition (OCR) ... use "detail": "original" when supported.'
                     "detail": "original"]
                ]
            ]]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw Failure.http(http.statusCode, String(text.prefix(300)))
        }

        guard let answer = extractText(from: data), !answer.isEmpty else {
            throw Failure.malformedResponse
        }
        return answer
    }

    /// Pulls the text out of a Responses payload without assuming one exact shape — the response
    /// carries reasoning items alongside the message, and their order is not guaranteed.
    static func extractText(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let convenience = root["output_text"] as? String { return convenience }

        guard let output = root["output"] as? [[String: Any]] else { return nil }

        var pieces: [String] = []
        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for block in content {
                if let text = block["text"] as? String { pieces.append(text) }
            }
        }
        return pieces.isEmpty ? nil : pieces.joined(separator: "\n")
    }
}
