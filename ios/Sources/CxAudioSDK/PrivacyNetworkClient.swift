import Foundation
import WebKit

internal final class PrivacyNetworkClient {
    static let shared = PrivacyNetworkClient()
    private init() {}

    func data(
        request: URLRequest,
        purpose: PrivacyRequestPurpose,
        completion: @escaping (Data?, URLResponse?, Error?) -> Void
    ) {
        guard purpose == .adRequest || purpose == .vastWrapper else {
            sendData(request: request, purpose: purpose, completion: completion)
            return
        }

        DispatchQueue.main.async {
            WebViewUserAgent.shared.resolve { userAgent in
                var adRequest = request
                if let userAgent {
                    adRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                }
                self.sendData(request: adRequest, purpose: purpose, completion: completion)
            }
        }
    }

    private func sendData(
        request: URLRequest,
        purpose: PrivacyRequestPurpose,
        completion: @escaping (Data?, URLResponse?, Error?) -> Void
    ) {
        do {
            let enforced = try enforce(request, purpose: purpose)
            let delegate = RedirectDelegate(purpose: purpose)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            var session: URLSession!
            session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            session.dataTask(with: enforced) { data, response, error in
                completion(data, response, error)
                session.finishTasksAndInvalidate()
                session = nil
            }.resume()
        } catch {
            completion(nil, nil, error)
        }
    }

    func download(
        request: URLRequest,
        purpose: PrivacyRequestPurpose,
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        do {
            let enforced = try enforce(request, purpose: purpose)
            let delegate = RedirectDelegate(purpose: purpose)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            var session: URLSession!
            session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            session.downloadTask(with: enforced) { temporaryURL, response, error in
                defer {
                    session.finishTasksAndInvalidate()
                    session = nil
                }
                if let error { completion(.failure(error)); return }
                if let response = response as? HTTPURLResponse,
                   !(200..<300).contains(response.statusCode) {
                    completion(.failure(CxAudioError.httpStatus(
                        response.statusCode,
                        response.url ?? enforced.url!
                    )))
                    return
                }
                guard let temporaryURL else {
                    completion(.failure(CxAudioError.invalidOption("Creative download was empty")))
                    return
                }
                let extensionValue = enforced.url?.pathExtension ?? ""
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent("cx-audio-\(UUID().uuidString)")
                    .appendingPathExtension(extensionValue)
                do {
                    try FileManager.default.moveItem(at: temporaryURL, to: destination)
                    completion(.success(destination))
                } catch {
                    completion(.failure(error))
                }
            }.resume()
        } catch {
            completion(.failure(error))
        }
    }

    private func enforce(_ request: URLRequest, purpose: PrivacyRequestPurpose) throws -> URLRequest {
        guard let url = request.url else { throw CxAudioError.invalidURL("") }
        var result = request
        result.url = try PrivacyEnforcer.enforce(url, purpose: purpose)
        result.setValue(nil, forHTTPHeaderField: "Cookie")
        return result
    }
}

@MainActor
private final class WebViewUserAgent {
    static let shared = WebViewUserAgent()
    private var cachedUserAgent: String?
    private var webView: WKWebView?
    private var pending: [(String?) -> Void] = []

    func resolve(_ completion: @escaping (String?) -> Void) {
        if let cachedUserAgent {
            completion(cachedUserAgent)
            return
        }

        pending.append(completion)
        guard webView == nil else { return }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        webView = view
        // Read the platform value from the blank view without loading a page.
        view.evaluateJavaScript("navigator.userAgent") { [weak view] value, _ in
            guard let view, self.webView === view else { return }
            let userAgent = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.finish(userAgent.flatMap { $0.isEmpty ? nil : $0 })
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak view] in
            guard let view, self.webView === view else { return }
            self.finish(nil)
        }
    }

    private func finish(_ userAgent: String?) {
        cachedUserAgent = userAgent
        webView = nil
        let completions = pending
        pending.removeAll()
        completions.forEach { $0(userAgent) }
    }
}

private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let purpose: PrivacyRequestPurpose
    init(purpose: PrivacyRequestPurpose) { self.purpose = purpose }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url,
              let enforcedURL = try? PrivacyEnforcer.enforce(url, purpose: purpose) else {
            completionHandler(nil)
            return
        }
        var enforced = request
        enforced.url = enforcedURL
        enforced.setValue(nil, forHTTPHeaderField: "Cookie")
        completionHandler(enforced)
    }
}
