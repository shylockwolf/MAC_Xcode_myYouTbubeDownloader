import AppKit
import Foundation
import WebKit

/// 抖音视频的解析结果。
nonisolated struct DouyinVideo: Sendable {
    /// 带签名的 CDN 媒体直链。
    let mediaURL: String
    let title: String
    let author: String
    let coverURL: String?
    /// 发布时间。
    let publishedAt: Date?
}

/// 抖音解析。
///
/// 抖音的详情接口要求 `a_bogus` 签名，该签名由站点前端的 JS 按请求实时计算，
/// 没有可复用的静态方案。因此这里让 App 内嵌的 WebView 执行抖音自己的脚本，
/// 从页面里取出已经签好名的媒体直链。
///
/// WebView 放在屏幕外的窗口里：页面必须处于渲染状态才会去取媒体资源，
/// 但窗口始终不显示在用户面前。
@MainActor
final class DouyinResolver {
    enum Failure: LocalizedError {
        case notALink
        case unsupportedFormat
        case resolveFailed(String)

        var errorDescription: String? {
            switch self {
            case .notALink:
                return "不是有效的抖音链接"
            case .unsupportedFormat:
                return "暂不支持该抖音链接格式"
            case .resolveFailed(let message):
                return "抖音解析失败：\(message)"
            }
        }
    }

    /// 抖音解析专用的持久数据存储标识，跨启动复用。
    /// 抖音 Argus 风控区分「回访」与「全新访客」：非持久存储每次都是全新会话、
    /// 页面 JS 算出的 ttwid/msToken 也留不住，必然反复触发 jsvmprt 挑战页。
    private static let dataStoreIdentifier = UUID(uuidString: "6F3B2A71-9C4E-4D08-B5A2-1D7E8C9F0A63")!

    /// 抖音站点会用到的 Cookie，缺失会被风控拦下。
    private static let cookieNames = [
        "ttwid", "s_v_web_id", "__ac_nonce", "sessionid", "sessionid_ss", "sid_tt", "sid_guard",
        "uid_tt", "uid_tt_ss", "passport_csrf_token", "passport_csrf_token_default", "UIFID",
        "__ac_signature", "web_sign_token", "bd_ticket_guard_ticket", "msToken", "odin_tt",
        "n_mh", "m_mh", "x_tt_token", "has_biz_token", "IsDouyinActive",
        "passport_assist_user", "login_time",
    ]

    private let timeout: TimeInterval

    init(timeout: TimeInterval = 45) {
        self.timeout = timeout
    }

    /// 解析抖音链接，返回带签名的媒体直链。
    func resolve(_ link: String) async throws -> DouyinVideo {
        let pageURL = try await Self.expand(link)
        // 抖音的视频信息匿名也能拿到，Chrome 的 cookie 只是让风控更宽松。
        // 这里读不到 cookie 不算失败，因此读取失败也不中断解析。
        let cookies = (try? ChromeCookieStore.cookies(named: Self.cookieNames, hostSuffix: "douyin.com")) ?? [:]

        let configuration = WKWebViewConfiguration()
        // 用独立于应用默认数据的持久存储：既能让挑战脚本产出的 ttwid/msToken
        // 在多次解析间累积（像真实浏览器回访），又不污染默认存储。
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.dataStoreIdentifier)
        // 在页面脚本执行前挂钩详情接口，才能抓到已签名的响应。
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: Self.captureScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: configuration)
        // WebKit 默认 UA 是 Safari，与注入的 Chrome Cookie 指纹不一致会被风控盯上。
        // 显式设成与短链跳转、真实 Chrome 一致的 UA。
        webView.customUserAgent = Self.userAgent
        // 完全离屏（-10000）的窗口不参与合成，页面的 requestAnimationFrame /
        // visibilityState 会被停摆，抖音的 jsvmprt 挑战脚本跑不完。
        // 改为放到主屏内但透明 + 置底 + 忽略鼠标：既参与渲染，又不打扰用户。
        let window = NSWindow(
            contentRect: webView.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = webView
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        if let screen = NSScreen.main {
            let origin = NSPoint(
                x: screen.frame.midX - webView.frame.width / 2,
                y: screen.frame.midY - webView.frame.height / 2
            )
            window.setFrameOrigin(origin)
        }
        window.orderFront(nil)

        defer {
            webView.stopLoading()
            window.orderOut(nil)
        }

        await Self.inject(cookies, into: webView)
        webView.load(URLRequest(url: pageURL))

        let payload = try await Self.waitForPayload(in: webView, timeout: timeout)
        guard let mediaURL = payload.mediaURL, !mediaURL.isEmpty else {
            throw Failure.resolveFailed("未取到视频地址")
        }
        return DouyinVideo(
            mediaURL: mediaURL,
            title: payload.title,
            author: payload.author,
            coverURL: payload.coverURL,
            publishedAt: payload.publishedAt
        )
    }

    // MARK: - 短链展开

    /// 把抖音链接统一成正式的视频地址。
    static func expand(_ link: String) async throws -> URL {
        guard let address = URL(string: link) else { throw Failure.notALink }
        let host = address.host?.lowercased() ?? ""
        // 短链要先判断：v.douyin.com 也是 .douyin.com 的子域。
        if host == "v.douyin.com" {
            guard let id = try await followShortLink(address) else { throw Failure.unsupportedFormat }
            return URL(string: "https://www.douyin.com/video/\(id)")!
        }
        if host == "douyin.com" || host.hasSuffix(".douyin.com")
            || host == "iesdouyin.com" || host.hasSuffix(".iesdouyin.com") {
            guard let id = DouyinLink.videoKey(in: address) else { throw Failure.unsupportedFormat }
            return URL(string: "https://www.douyin.com/video/\(id)")!
        }
        throw Failure.notALink
    }

    /// 短链会先跳到分享页，分享页里带着视频 ID。
    ///
    /// 这里手动跟一跳，读取 Location 而不是依赖自动重定向的最终地址，
    /// 因为自动重定向会一路走到正式地址并收到 404。
    private static func followShortLink(_ address: URL) async throws -> String? {
        var request = URLRequest(url: address)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        let delegate = RedirectCapture()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        _ = try? await session.data(for: request)
        guard let location = delegate.location else { return nil }
        // 分享页路径形如 /share/video/<id>/
        let segments = location.path.split(separator: "/")
        guard let id = segments.last, id.allSatisfy(\.isNumber), !id.isEmpty else { return nil }
        return String(id)
    }

    /// 只记录第一次重定向，不继续跟随。
    private final class RedirectCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: URL?

        var location: URL? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            lock.lock()
            if stored == nil { stored = request.url }
            lock.unlock()
            completionHandler(nil)
        }
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36"

    // MARK: - Cookie 注入

    private static func inject(_ cookies: [String: String], into webView: WKWebView) async {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        for (name, value) in cookies {
            let properties: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: ".douyin.com",
                .path: "/",
                .secure: true,
                .expires: Date().addingTimeInterval(3600),
            ]
            if let cookie = HTTPCookie(properties: properties) {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.setCookie(cookie) { continuation.resume() }
                }
            }
        }
    }

    // MARK: - 页面取数

    private struct Payload {
        var mediaURL: String?
        var title: String
        var author: String
        var coverURL: String?
        var publishedAt: Date?
    }

    /// 页面脚本：挂钩 fetch 与 XHR，把详情接口的响应留下来。
    ///
    /// 页面本身是客户端渲染的，meta 标签里没有标题与封面，
    /// 但详情接口的响应里有全部字段。
    ///
    /// 结果存在 sessionStorage 里：页面加载后常有软导航，
    /// 挂在 window 上的值会被新文档清空。
    private static let captureScript = """
    (() => {
      // 只关心详情接口，其它 aweme 接口的响应结构不同。
      const isDetail = (url) => /\\/aweme\\/v1\\/web\\/aweme\\/detail\\//.test(url || '');
      const store = (text) => { try { sessionStorage.setItem('__dyDetail', text); } catch (error) {} };
      const originalFetch = window.fetch;
      window.fetch = function(...args) {
        const url = typeof args[0] === 'string' ? args[0] : (args[0] && args[0].url);
        const promise = originalFetch.apply(this, args);
        if (isDetail(url)) {
          promise.then(response => response.clone().text())
            .then(store)
            .catch(() => {});
        }
        return promise;
      };
      const originalOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(method, url, ...rest) {
        this.__dyUrl = url;
        return originalOpen.call(this, method, url, ...rest);
      };
      const originalSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.send = function(...args) {
        this.addEventListener('load', () => {
          if (isDetail(this.__dyUrl)) {
            try { store(this.responseText); } catch (error) {}
          }
        });
        return originalSend.apply(this, args);
      };
    })();
    """

    /// 从页面里读取已捕获的详情响应。
    private static let payloadScript = """
    (() => {
      const raw = (() => { try { return sessionStorage.getItem('__dyDetail') || ''; } catch (error) { return ''; } })();
      if (!raw) return '';
      try {
        const detail = JSON.parse(raw).aweme_detail;
        if (!detail) return '';
        const video = detail.video || {};
        const urls = (video.play_addr || {}).url_list || [];
        // 直链在列表里的顺序不固定，挑带签名的 CDN 地址。
        const media = urls.find(u => /douyinvod\\.com/.test(u)) || urls[0] || '';
        return JSON.stringify({
          mediaURL: media,
          title: detail.desc || '',
          author: (detail.author || {}).nickname || '',
          coverURL: ((video.cover || {}).url_list || [])[0] || '',
          publishedAt: detail.create_time || null
        });
      } catch (error) { return ''; }
    })()
    """

    private static func waitForPayload(in webView: WKWebView, timeout: TimeInterval) async throws -> Payload {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // 用 try 而不是 try?：被取消时要立即中止，否则会一直空等到超时，
            // 期间继续占用并发下载位。
            try await Task.sleep(for: .milliseconds(400))
            let raw = await evaluate(webView, payloadScript)
            guard let raw, !raw.isEmpty,
                  let data = raw.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let mediaURL = object["mediaURL"] as? String,
               mediaURL.hasPrefix("http"), mediaURL.contains("douyinvod.com") {
                return Payload(
                    mediaURL: mediaURL,
                    title: object["title"] as? String ?? "",
                    author: object["author"] as? String ?? "",
                    coverURL: (object["coverURL"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    publishedAt: (object["publishedAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
                )
            }
        }
        // 详情响应没抓到时，退回页面上的 video 元素，至少把视频地址拿到。
        let fallback = await evaluate(webView, fallbackScript)
        if let fallback, !fallback.isEmpty,
           let data = fallback.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let mediaURL = object["mediaURL"] as? String, mediaURL.contains("douyinvod.com") {
            return Payload(
                mediaURL: mediaURL,
                title: object["title"] as? String ?? "",
                author: "",
                coverURL: nil,
                publishedAt: nil
            )
        }
        // 页面打开了但没拿到地址，多半是被挡在登录或验证环节。
        let blocked = await evaluate(webView, blockedScript)
        if blocked == "login" {
            throw Failure.resolveFailed("页面要求登录，请在 Chrome 登录抖音后重试")
        }
        if blocked == "captcha" {
            throw Failure.resolveFailed("页面触发了人机验证，请稍后重试")
        }
        throw Failure.resolveFailed("等待页面加载超时")
    }

    /// 判断页面是否被登录框或验证码挡住。
    private static let blockedScript = """
    (() => {
      const text = (document.body && document.body.innerText) || '';
      if (/扫码登录|验证码登录|密码登录|登录后/.test(text)) return 'login';
      if (/验证码|滑块|安全验证|点击验证/.test(text)) return 'captcha';
      return '';
    })()
    """

    /// 详情接口没响应时的兜底：从已加载的资源里找视频直链。
    private static let fallbackScript = """
    (() => {
      const video = document.querySelector('video');
      let mediaURL = video?.currentSrc || video?.src || '';
      if (!mediaURL || !/douyinvod\\.com/.test(mediaURL)) {
        const hit = performance.getEntriesByType('resource')
          .map(entry => entry.name)
          .find(url => /douyinvod\\.com/.test(url) && /\\/video\\/tos/.test(url));
        mediaURL = hit || '';
      }
      if (!mediaURL) return '';
      const meta = (name) => document.querySelector(`meta[name="${name}"]`)?.content || '';
      const description = meta('description');
      const authorMatch = description.match(/ - (.+?)于\\d{8}发布在抖音/);
      const dateMatch = description.match(/于(\\d{8})发布在抖音/);
      let publishedAt = null;
      if (dateMatch) {
        const digits = dateMatch[1];
        const parsed = Date.parse(`${digits.slice(0,4)}-${digits.slice(4,6)}-${digits.slice(6,8)}T00:00:00+08:00`);
        if (!Number.isNaN(parsed)) publishedAt = parsed / 1000;
      }
      return JSON.stringify({
        mediaURL: mediaURL,
        title: meta('lark:url:video_title') || (document.title || '').replace(/\\s*-\\s*抖音$/, ''),
        author: authorMatch ? authorMatch[1] : '',
        coverURL: meta('lark:url:video_cover_image_url') || '',
        publishedAt: publishedAt
      });
    })()
    """

    private static func evaluate(_ webView: WKWebView, _ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { value, _ in
                continuation.resume(returning: value as? String)
            }
        }
    }
}
