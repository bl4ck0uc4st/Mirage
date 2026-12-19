import Foundation
import WebKit

/// A few of the built-in public feeds are usable from native apps but fail in
/// a file-based WebKit page. Fix the exact endpoints, without accepting URLs,
/// headers or request bodies from the wallpaper.
enum DeckFeed: String, CaseIterable, Sendable {
    case guardian = "https://www.theguardian.com/uk/rss"
    case economist = "https://www.economist.com/latest/rss.xml"
    case technology = "https://feeds.bbci.co.uk/news/technology/rss.xml"
    case nasa = "https://firms.modaps.eosdis.nasa.gov/data/active_fire/noaa-20-viirs-c2/csv/J1_VIIRS_C2_Global_24h.csv"

    var limit: Int { self == .nasa ? 16 * 1024 * 1024 : 2 * 1024 * 1024 }

    func read(_ bytes: Data, now: Date) throws -> String {
        guard !bytes.isEmpty, bytes.count <= limit,
              let text = String(data: bytes, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        if self != .nasa {
            guard text.prefix(2048).lowercased().contains("<rss") else { throw URLError(.cannotParseResponse) }
            return text
        }
        // The project plots up to 1,500 events. Reduce the global CSV once, off
        // the UI thread, without replicating the full file in each web view.
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-ddHHmm"
        let cutoff = format.string(from: now.addingTimeInterval(-86400))
        let latest = format.string(from: now)
        var remaining = text[...]
        func nextLine() -> Substring? {
            guard !remaining.isEmpty else { return nil }
            let line = remaining.prefix(while: { !$0.isNewline })
            remaining = remaining[line.endIndex...].dropFirst()
            return line
        }
        guard let header = nextLine() else { throw URLError(.cannotParseResponse) }
        let names = header.split(separator: ",")
        guard let lat = names.firstIndex(of: "latitude"), let lon = names.firstIndex(of: "longitude"),
              let power = names.firstIndex(of: "frp"), let confidence = names.firstIndex(of: "confidence"),
              let date = names.firstIndex(of: "acq_date"), let time = names.firstIndex(of: "acq_time")
        else { throw URLError(.cannotParseResponse) }
        var points: [(Double, Double, Double)] = []
        let required = max(lat, lon, power, confidence, date, time)
        while let line = nextLine() {
            let c = line.split(separator: ",", omittingEmptySubsequences: false)
            guard c.count > required, c[confidence] != "l", (Int(c[confidence]) ?? 100) >= 30,
                  let hhmm = Int(c[time]), (0...2359).contains(hhmm), hhmm % 100 < 60 else { continue }
            guard c[date].utf8.count == 10 else { continue }
            let stamp = c[date] + String(format: "%04d", hhmm)
            guard stamp >= cutoff, stamp <= latest, let x = Double(c[lon]), let y = Double(c[lat]),
                  (-180...180).contains(x), (-90...90).contains(y) else { continue }
            let intensity = Double(c[power]) ?? 1
            points.append((x, y, intensity.isFinite && intensity > 0 ? intensity : 1))
        }
        guard !points.isEmpty else { throw URLError(.cannotParseResponse) }
        points.sort { $0.2 > $1.2 }
        let output = points.prefix(1500).map { [$0.0, $0.1, $0.2] }
        let result = try JSONSerialization.data(withJSONObject: ["total": points.count, "pts": output])
        return String(decoding: result, as: UTF8.self)
    }
}

private final class FeedPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// One bounded in-memory cache for all displays. Briefly cache errors to avoid retry storms.
private actor FeedReader {
    static let shared = FeedReader()
    private var entries: [DeckFeed: (Date, Task<String, Error>)] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 24
        return URLSession(configuration: config, delegate: FeedPolicy(), delegateQueue: nil)
    }()

    func read(_ feed: DeckFeed) async throws -> String {
        if let (expiration, work) = entries[feed], expiration > Date() { return try await work.value }
        let work = Task.detached(priority: .utility) { [session] () throws -> String in
            guard let url = URL(string: feed.rawValue) else { throw URLError(.badURL) }
            let (stream, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.expectedContentLength <= feed.limit else {
                stream.task.cancel()
                throw URLError(.badServerResponse)
            }
            var data = Data()
            data.reserveCapacity(max(0, Int(http.expectedContentLength)))
            for try await byte in stream {
                guard data.count < feed.limit else {
                    stream.task.cancel()
                    throw URLError(.dataLengthExceedsMaximum)
                }
                data.append(byte)
            }
            return try feed.read(data, now: Date())
        }
        entries[feed] = (Date().addingTimeInterval(feed == .nasa ? 3600 : 600), work)
        do { return try await work.value }
        catch {
            entries[feed] = (Date().addingTimeInterval(120), work)
            throw error
        }
    }
}

@MainActor
final class DeckFeeds: NSObject, WKScriptMessageHandlerWithReply {
    let entry: URL
    init(entry: URL) { self.entry = entry }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard entry.isFileURL, message.frameInfo.isMainFrame, message.frameInfo.request.url == entry,
              message.webView?.url == entry, let name = message.body as? String,
              let feed = DeckFeed(rawValue: name) else { replyHandler(nil, "Unsupported feed"); return }
        Task {
            do { replyHandler(try await FeedReader.shared.read(feed), nil) }
            catch { replyHandler(nil, "Public feed unavailable") }
        }
    }

    static func install(in controller: WKUserContentController, for entry: URL) {
        guard entry.isFileURL, entry.lastPathComponent == "index.html",
              let data = try? JSONEncoder().encode(DeckFeed.allCases.map(\.rawValue)) else { return }
        controller.addScriptMessageHandler(DeckFeeds(entry: entry), contentWorld: .page, name: "mirageDeckFeed")
        let script = #"""
        (() => {
          if (location.protocol !== 'file:') return;
          const known = new Set(\#(String(decoding: data, as: UTF8.self)));
          const original = window.fetch;
          window.fetch = async function(resource, options) {
            if (!known.has(resource) || (options?.method && options.method !== 'GET'))
              return original.apply(this, arguments);
            const text = await window.webkit.messageHandlers.mirageDeckFeed.postMessage(resource);
            if (options?.signal?.aborted) throw new DOMException('Cancelled', 'AbortError');
            if (resource === '\#(DeckFeed.nasa.rawValue)') {
              const originalParser = window.parseFires;
              if (typeof originalParser !== 'function') throw new Error('Unsupported map');
              const marker = 'mirage-viirs-' + Date.now();
              const reduced = JSON.parse(text);
              window.parseFires = value => {
                if (value !== marker) return originalParser(value);
                window.parseFires = originalParser;
                return reduced;
              };
              return new Response(marker);
            }
            return new Response(text, {headers:{'Content-Type':'application/rss+xml'}});
          };
        })();
        """#
        controller.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
}
