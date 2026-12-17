import SwiftUI
import WebKit
import Network
import UIKit

@main struct VRApp: App {
    var body: some Scene { WindowGroup { Root().ignoresSafeArea().preferredColorScheme(.dark) } }
}
struct Root: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> VRController { VRController() }
    func updateUIViewController(_ uiViewController: VRController, context: Context) {}
}
final class VRController: UIViewController, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private let server = LocalServer()
    private var engine: WKWebView!
    private let panel = UIView()
    private var pages: [String: WKWebView] = [:]
    private var active: String?
    private let urls = ["instagram":"https://www.instagram.com/", "youtube":"https://m.youtube.com/", "spotify":"https://open.spotify.com/", "chatgpt":"https://chatgpt.com/", "claude":"https://claude.ai/"]
    override var prefersStatusBarHidden: Bool { true }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let config = configuration()
        config.userContentController.add(WeakHandler(self), name: "appWindow")
        engine = WKWebView(frame: .zero, configuration: config)
        engine.uiDelegate = self; engine.navigationDelegate = self
        engine.scrollView.bounces = false
        engine.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(engine)
        NSLayoutConstraint.activate([
            engine.leadingAnchor.constraint(equalTo: view.leadingAnchor), engine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            engine.topAnchor.constraint(equalTo: view.topAnchor), engine.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        panel.backgroundColor = .black
        panel.layer.cornerRadius = 10; panel.clipsToBounds = true
        panel.isHidden = true; view.addSubview(panel)
        server.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let url): self.engine.load(URLRequest(url: url))
                case .failure(let error): self.notice(error.localizedDescription)
                }
            }
        }
    }
    private func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        return c
    }
    private func trusted(_ o: WKSecurityOrigin) -> Bool {
        o.host == "127.0.0.1" && o.protocol == "http" && o.port == Int(server.port)
    }
    private func trusted(_ u: URL) -> Bool {
        u.host == "127.0.0.1" && u.scheme == "http" && u.port == Int(server.port)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "appWindow", message.webView === engine, message.frameInfo.isMainFrame,
              trusted(message.frameInfo.securityOrigin), let b = message.body as? [String: Any],
              let kind = b["kind"] as? String else { return }
        func num(_ k: String) -> Double? {
            guard let n = b[k] as? NSNumber, n.doubleValue.isFinite else { return nil }
            return n.doubleValue
        }
        switch kind {
        case "open":
            guard let key = b["key"] as? String, let target = urls[key], let url = URL(string: target) else { return }
            active = key; panel.isHidden = true
            for w in pages.values { w.isHidden = true }
            if let w = pages[key] { w.isHidden = false; return }
            let w = WKWebView(frame: panel.bounds, configuration: configuration())
            w.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            w.uiDelegate = self; w.navigationDelegate = self
            w.scrollView.bounces = false
            pages[key] = w; panel.addSubview(w)
            w.load(URLRequest(url: url))
        case "hide": panel.isHidden = true; active = nil
        case "frame":
            guard let key = active, b["key"] as? String == key, b["visible"] as? Bool == true,
                  let x = num("x"), let y = num("y"), let w = num("w"), let h = num("h"),
                  let vw = num("vw"), let vh = num("vh"), vw > 0, vh > 0, w > 0, h > 0,
                  w < vw * 8, h < vh * 8 else { panel.isHidden = true; return }
            let sx = view.bounds.width / CGFloat(vw), sy = view.bounds.height / CGFloat(vh)
            panel.frame = CGRect(x: CGFloat(x)*sx, y: CGFloat(y)*sy, width: CGFloat(w)*sx, height: CGFloat(h)*sy)
            panel.isHidden = false
        case "back": if let key = active { pages[key]?.goBack() }
        case "reload": if let key = active { pages[key]?.reload() }
        case "tap", "scroll":
            guard !panel.isHidden, let key = active, let w = pages[key],
                  let x = num("x"), let y = num("y"), (0...1).contains(x), (0...1).contains(y) else { return }
            if kind == "tap" {
                w.evaluateJavaScript("(()=>{const e=document.elementFromPoint(innerWidth*\(x),innerHeight*\(y));if(e)e.click();})()", completionHandler: nil)
            } else if let dy = num("dy"), abs(dy) <= 1 {
                let s = w.scrollView, maxY = max(0, s.contentSize.height - s.bounds.height)
                s.setContentOffset(CGPoint(x:s.contentOffset.x,y:min(maxY,max(0,s.contentOffset.y+CGFloat(dy)*s.bounds.height))), animated:false)
            }
        default: break
        }
    }
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(webView === engine && frame.isMainFrame && trusted(origin) ? .prompt : .deny)
    }
    func webView(_ webView: WKWebView, requestDeviceOrientationAndMotionPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(webView === engine && frame.isMainFrame && trusted(origin) ? .prompt : .deny)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if webView !== engine {
            decisionHandler(["https","about","blob","data"].contains(url.scheme ?? "") ? .allow : .cancel); return
        }
        if trusted(url) { decisionHandler(.allow); return }
        if action.targetFrame?.isMainFrame == false && ["https","about","blob","data"].contains(url.scheme ?? "") { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        if action.navigationType == .linkActivated && url.scheme == "https" { UIApplication.shared.open(url) }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url, url.scheme == "https" {
            if webView === engine { UIApplication.shared.open(url) } else { webView.load(navigationAction.request) }
        }
        return nil
    }
    private func notice(_ message: String) {
        guard presentedViewController == nil else { return }
        let a = UIAlertController(title: "VR", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default)); present(a, animated: true)
    }
}
final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: VRController?
    init(_ target: VRController) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}
final class LocalServer {
    let port: UInt16 = 18765
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "VR.loopback")
    private var files: [String: Data] = [:]
    func start(_ callback: @escaping (Result<URL, Error>) -> Void) {
        do {
            guard let dir = Bundle.main.url(forResource: "Web", withExtension: nil) else {
                throw NSError(domain: "VR", code: 1, userInfo: [NSLocalizedDescriptionKey: "Bundled Web folder missing."])
            }
            for file in ["index.html", "cast.html"] { files["/" + file] = try Data(contentsOf: dir.appendingPathComponent(file)) }
            let p = NWParameters.tcp
            p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
            let l = try NWListener(using: p); listener = l
            var reported = false
            l.stateUpdateHandler = { [weak self] state in
                guard let self = self, !reported else { return }
                switch state {
                case .ready: reported = true; callback(.success(URL(string: "http://127.0.0.1:\(self.port)/index.html")!))
                case .failed(let error): reported = true; callback(.failure(error))
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.handle(c) }
            l.start(queue: queue)
        } catch { callback(.failure(error)) }
    }
    private func handle(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 10) { c.cancel() }
        receive(c, accumulated: Data())
    }
    private func receive(_ c: NWConnection, accumulated: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, done, error in
            guard let self = self else { c.cancel(); return }
            var all = accumulated; if let data = data { all.append(data) }
            guard all.count <= 32768, error == nil else { c.cancel(); return }
            if let request = String(data: all, encoding: .utf8), request.contains("\r\n\r\n") {
                let fields = request.components(separatedBy: "\r\n").first?.split(separator: " ") ?? []
                guard fields.count >= 2, fields[0] == "GET" || fields[0] == "HEAD" else { self.respond(c, code: "405 Method Not Allowed", body: Data(), head: false); return }
                let path = String(fields[1]).components(separatedBy: "?").first ?? ""
                let key = path == "/" ? "/index.html" : path
                if let body = self.files[key] { self.respond(c, code: "200 OK", body: body, head: fields[0] == "HEAD") }
                else { self.respond(c, code: "404 Not Found", body: Data(), head: fields[0] == "HEAD") }
            } else if !done { self.receive(c, accumulated: all) } else { c.cancel() }
        }
    }
    private func respond(_ c: NWConnection, code: String, body: Data, head: Bool) {
        var response = Data("HTTP/1.1 \(code)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\nCache-Control: no-cache\r\nX-Content-Type-Options: nosniff\r\n\r\n".utf8)
        if !head { response.append(body) }
        c.send(content: response, completion: .contentProcessed { _ in c.cancel() })
    }
    deinit { listener?.cancel() }
}