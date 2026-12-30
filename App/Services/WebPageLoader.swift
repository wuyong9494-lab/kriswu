import WebKit

/// 用一个看不见的网页浏览器打开值班网站并取回渲染后的页面。
/// 和「网页登录」共用同一份 Cookie，所以只要在 App 里登录过，这里就是登录状态；
/// 用 JavaScript 动态加载的排班页面也能拿到内容。
@MainActor
final class WebPageLoader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Error>?
    private let username: String
    private let password: String
    /// 只把账号密码交给这个网站（HTTP 认证）
    private var trustedOrigin = ""
    /// 到这个时间就不再翻页、不再补发请求，尽快结束（后台只有约 30 秒）
    private var deadline: Date?
    private var outOfTime: Bool { deadline.map { Date() > $0 } ?? false }
    /// 补发数据请求很快（每个零点几秒），比翻页多给几秒
    private var outOfRequestTime: Bool { deadline.map { Date() > $0.addingTimeInterval(6) } ?? false }

    private init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    struct Page {
        var html: String
        /// 网页加载时向服务器取数据的请求（只在内存里，不保存）
        var captured: [CapturedRequest]
        /// replay 里要求重新发出的请求的返回内容
        var replies: [String]
        /// replies 里每一条对应的请求（同样的顺序）
        var replyRequests: [CapturedRequest] = []
        /// 额外打开的页面（如「值班查看」）的内容
        var extraHTML: [String]
        /// 打开额外页面后，afterTabs 要求重新发出的请求的返回内容（如其它几周的全员排班）
        var extraReplies: [String]
        /// 最后停在的网址
        var url: String? = nil
    }

    /// 打开网页（必要时自动登录），记录网页取数据的请求；
    /// replay 根据记录挑出要再发一次的请求（比如把日期改成下一周），在同一个页面里用同样的登录状态发出。
    /// pager：打开额外页面后依次点这些翻页按钮（如「上一天」最多 7 次、「下一天」最多 21 次），
    /// 每翻一页记下内容；页面不再变化就换下一个按钮。
    static func load(url: URL, username: String, password: String, extraTabs: [String] = [],
                     pager: [(label: String, steps: Int)] = [],
                     afterTabs: ([CapturedRequest]) -> [CapturedRequest] = { _ in [] },
                     desktop: Bool = false, timeBudget: TimeInterval? = nil,
                     replay: ([CapturedRequest]) -> [CapturedRequest]) async throws -> Page {
        let loader = WebPageLoader(username: username, password: password)
        loader.deadline = timeBudget.map { Date().addingTimeInterval($0) }
        guard let origin = DutySite.origin(url.absoluteString) else { throw URLError(.badURL) }
        loader.trustedOrigin = origin
        return try await loader.load(url, extraTabs: extraTabs, pager: pager, afterTabs: afterTabs, desktop: desktop, replay: replay)
    }

    /// 电脑浏览器的标识：网站据此显示电脑版页面（电脑版「值班查看」上有各组工作内容）。
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// 让网页以为是在电脑上打开：屏幕与视口 1440 宽、没有触摸屏、覆盖 mediaQuery，并把页面 viewport 锁定 1440 宽可缩放。
    /// 很多网站按 window.innerWidth / clientWidth / @media（而不是浏览器标识）决定显示手机版还是电脑版。
    static let desktopScript = """
    (function () {
      if (window.__desktopMode) return;
      window.__desktopMode = true;
      var W = 1440, H = 900;
      function def(o, k, v) { try { Object.defineProperty(o, k, { get: function () { return v; }, configurable: true }); } catch (e) {} }
      def(screen, 'width', W); def(screen, 'availWidth', W); def(screen, 'height', H); def(screen, 'availHeight', H);
      def(window, 'outerWidth', W); def(window, 'outerHeight', H);
      var origInnerW = Object.getOwnPropertyDescriptor(window, 'innerWidth') || Object.getOwnPropertyDescriptor(Window.prototype, 'innerWidth');
      var origInnerH = Object.getOwnPropertyDescriptor(window, 'innerHeight') || Object.getOwnPropertyDescriptor(Window.prototype, 'innerHeight');
      try {
        Object.defineProperty(window, 'innerWidth', {
          get: function () { var r = origInnerW && origInnerW.get ? origInnerW.get.call(window) : 0; return Math.max(r || 0, W); },
          configurable: true
        });
        Object.defineProperty(window, 'innerHeight', {
          get: function () { var r = origInnerH && origInnerH.get ? origInnerH.get.call(window) : 0; return Math.max(r || 0, H); },
          configurable: true
        });
      } catch (e) {}
      var origClientW = Object.getOwnPropertyDescriptor(Element.prototype, 'clientWidth');
      if (origClientW && origClientW.get) {
        try {
          Object.defineProperty(Element.prototype, 'clientWidth', {
            get: function () {
              var v = origClientW.get.call(this);
              return (this === document.documentElement || this === document.body) ? Math.max(v || 0, W) : v;
            },
            configurable: true
          });
        } catch (e) {}
      }
      def(navigator, 'maxTouchPoints', 0); def(navigator, 'platform', 'MacIntel');
      function noTouch() {
        ['ontouchstart', 'ontouchend', 'ontouchmove', 'ontouchcancel'].forEach(function (k) {
          [window, document, document.documentElement, Window.prototype, Document.prototype,
           Element.prototype, HTMLElement.prototype].forEach(function (o) { try { if (o) delete o[k]; } catch (e) {} });
        });
        try { delete window.TouchEvent; } catch (e) {}
      }
      noTouch();
      try { delete window.orientation; } catch (e) {}
      var mm = window.matchMedia;
      if (mm) {
        function fakeMQL(q, matches) {
          return { matches: matches, media: q, onchange: null, addListener: function () {}, removeListener: function () {},
                   addEventListener: function () {}, removeEventListener: function () {}, dispatchEvent: function () { return false; } };
        }
        window.matchMedia = function (q) {
          if (/pointer\\s*:\\s*coarse|hover\\s*:\\s*none/i.test(q)) return fakeMQL(q, false);
          var maxM = q.match(/max-width\\s*:\\s*(\\d+(?:\\.\\d+)?)px/i);
          if (maxM) return fakeMQL(q, parseFloat(maxM[1]) >= W);
          var minM = q.match(/min-width\\s*:\\s*(\\d+(?:\\.\\d+)?)px/i);
          if (minM) return fakeMQL(q, parseFloat(minM[1]) <= W);
          return mm.call(window, q);
        };
      }
      var content = 'width=' + W + ', initial-scale=0.28, minimum-scale=0.2, maximum-scale=3.0, user-scalable=yes';
      function fix(m) { if (m && m.name && m.name.toLowerCase() === 'viewport' && m.content !== content) m.content = content; }
      function ensure() {
        var list = document.querySelectorAll('meta[name=viewport]');
        if (list.length === 0 && (document.head || document.documentElement)) {
          var m = document.createElement('meta'); m.name = 'viewport'; m.content = content;
          (document.head || document.documentElement).appendChild(m);
        }
        list.forEach(fix);
      }
      ensure();
      new MutationObserver(function (records) {
        records.forEach(function (r) {
          if (r.type === 'attributes') fix(r.target);
          r.addedNodes && r.addedNodes.forEach(function (n) { if (n.tagName === 'META') fix(n); });
        });
      }).observe(document, { subtree: true, childList: true, attributes: true, attributeFilter: ['content', 'name'] });
      document.addEventListener('DOMContentLoaded', function () { ensure(); noTouch(); });
      // 页面脚本最早在 <head> 里就会判断，在第一个元素出现时再清一次
      new MutationObserver(function (r, o) { if (document.head) { noTouch(); ensure(); o.disconnect(); } })
        .observe(document, { childList: true, subtree: true });
    })();
    """

    /// 打开电脑版页面用的浏览器设置。
    static func applyDesktopMode(to config: WKWebViewConfiguration) {
        config.defaultWebpagePreferences.preferredContentMode = .desktop
        config.userContentController.addUserScript(
            WKUserScript(source: desktopScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    private func load(_ url: URL, extraTabs: [String], pager: [(label: String, steps: Int)],
                      afterTabs: ([CapturedRequest]) -> [CapturedRequest],
                      desktop: Bool,
                      replay: ([CapturedRequest]) -> [CapturedRequest]) async throws -> Page {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.userContentController.addUserScript(
            WKUserScript(source: Self.spyScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if desktop { Self.applyDesktopMode(to: config) }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: desktop ? 1440 : 390, height: desktop ? 900 : 844),
                                configuration: config)
        if desktop { webView.customUserAgent = Self.desktopUserAgent }
        webView.navigationDelegate = self
        self.webView = webView
        defer { self.webView = nil }

        // 被取消（系统收回后台时间、同步要用网站）：马上结束，不再干等网页加载
        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            if Task.isCancelled { finish(CancellationError()); return }
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
            // 网页一直不结束加载时也要能返回
            Task { @MainActor [weak self] in
                // 后台有时间限制时只等 15 秒
                let wait: UInt64 = self?.deadline == nil ? 35 : 15
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
                self?.finish(URLError(.timedOut))
            }
          }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(CancellationError()) }
        }

        var html = try await settledHTML(webView)
        guard DutySite.sameOrigin(webView.url, as: trustedOrigin) else { throw URLError(.badServerResponse) }

        // 打开的是登录页：用设置里的账号密码自动登录，轮询离开登录页后再回到目标排班地址
        if HTMLText.looksLikeLoginPage(html), !username.isEmpty, !password.isEmpty {
            let submitted = (try? await webView.callAsyncJavaScript(
                Self.autoLoginScript, arguments: ["u": username, "p": password, "expectedOrigin": trustedOrigin], in: nil, contentWorld: .page)) as? Bool ?? false
            if submitted {
                // 轮询等待登录跳转或表单消失（最多 6 秒，比盲等 3 秒更快且更稳）
                for _ in 0..<15 where !outOfTime && !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 400_000_000)
                    let probe = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
                    if !probe.isEmpty && !HTMLText.looksLikeLoginPage(probe) { break }
                }
                _ = try? await webView.callAsyncJavaScript(
                    "if (location.href !== target) location.assign(target); return true;",
                    arguments: ["target": url.absoluteString], in: nil, contentWorld: .page)
                html = try await settledHTML(webView)
            }
        }

        let captured = await capturedRequests(webView)
        let sent = await send(replay(captured), in: webView)
        let replies = sent.map { $0.reply }

        // 再点开其它标签页（如「值班查看」），拿全员排班和各组说明
        var extraHTML: [String] = []
        for tab in extraTabs {
            try Task.checkCancellation()
            // 空标签 = 就在当前页面翻页
            if !tab.isEmpty {
                let clicked = (try? await webView.callAsyncJavaScript(
                    Self.clickTabScript, arguments: ["label": tab], in: nil, contentWorld: .page)) as? Bool ?? false
                guard clicked else { continue }
            }
            var last = try await settledHTML(webView)
            if !tab.isEmpty { extraHTML.append(last) }
            for (label, steps) in pager {
                for _ in 0..<steps where !outOfTime && !Task.isCancelled {
                    let pressed = (try? await webView.callAsyncJavaScript(
                        Self.clickTabScript, arguments: ["label": label], in: nil, contentWorld: .page)) as? Bool ?? false
                    guard pressed, let html = try await changedHTML(webView, from: last) else { break }
                    extraHTML.append(html)
                    last = html
                }
            }
        }
        // 合并初始页与翻页后的抓包记录（避免翻页冲掉初始抓到的人员表/公告/我的分工接口）
        let allCaptured: [CapturedRequest]
        if extraHTML.isEmpty {
            allCaptured = captured
        } else {
            let after = await capturedRequests(webView)
            var seen = Set<String>()
            var merged: [CapturedRequest] = []
            for req in captured + after {
                let dedupKey = "\(req.method)|\(req.url)|\(req.requestBody ?? "")|\(req.body.count)"
                if seen.insert(dedupKey).inserted { merged.append(req) }
            }
            allCaptured = merged
        }
        let extraReplies = await send(afterTabs(allCaptured), in: webView).map { $0.reply }
        return Page(html: html, captured: allCaptured, replies: replies, replyRequests: sent.map { $0.request },
                    extraHTML: extraHTML, extraReplies: extraReplies,
                    url: webView.url?.absoluteString)
    }

    /// 在页面里用同样的请求头和登录状态发出请求，返回各自的内容（顺序和 requests 一样，失败的不要）。
    /// 一次并发 4 个：后台只有约 30 秒，逐个发太慢，一个月的逐天请求会来不及。
    private func send(_ requests: [CapturedRequest], in webView: WKWebView) async -> [(request: CapturedRequest, reply: String)] {
        var replies: [(request: CapturedRequest, reply: String)] = []
        var index = 0
        while index < requests.count && !outOfRequestTime && !Task.isCancelled {
            let chunk = Array(requests[index..<min(index + 4, requests.count)])
            index += chunk.count
            async let first = replayBatchItem(chunk, index: 0, in: webView)
            async let second = replayBatchItem(chunk, index: 1, in: webView)
            async let third = replayBatchItem(chunk, index: 2, in: webView)
            async let fourth = replayBatchItem(chunk, index: 3, in: webView)
            let (a, b, c, d) = await (first, second, third, fourth)
            let results = [a, b, c, d].prefix(chunk.count)
            for (i, text) in results.enumerated() {
                if let text { replies.append((chunk[i], text)) }
            }
        }
        return replies
    }

    private func replayBatchItem(_ chunk: [CapturedRequest], index: Int, in webView: WKWebView) async -> String? {
        guard chunk.indices.contains(index), !Task.isCancelled else { return nil }
        return await replayOne(chunk[index], in: webView)
    }

    /// 发一个请求；网络慢时可能超时，再试一次，免得整周排班丢掉
    private func replayOne(_ request: CapturedRequest, in webView: WKWebView) async -> String? {
        guard DutySite.sameOrigin(URL(string: request.url), as: trustedOrigin),
              DutySite.sameOrigin(webView.url, as: trustedOrigin) else { return nil }
        for attempt in 0..<2 where attempt == 0 || !outOfRequestTime {
            let reply = try? await webView.callAsyncJavaScript(
                Self.replayScript,
                arguments: ["url": request.url, "method": request.method, "headers": request.headers,
                            "body": request.requestBody ?? NSNull()],
                in: nil, contentWorld: .page)
            if let text = reply as? String { return text }
        }
        return nil
    }

    /// 点按钮后等页面变化（最多 4 秒）；没变化说明已经翻到头了，返回 nil。
    private func changedHTML(_ webView: WKWebView, from old: String) async throws -> String? {
        for _ in 0..<12 {
            try await Task.sleep(nanoseconds: 330_000_000)
            let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
            if !html.isEmpty && html != old {
                // 再等一下让内容画完整
                try await Task.sleep(nanoseconds: 400_000_000)
                return (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? html
            }
        }
        return nil
    }

    private func capturedRequests(_ webView: WKWebView) async -> [CapturedRequest] {
        let json = (try? await webView.evaluateJavaScript("JSON.stringify(window.__shiftSpy || [])")) as? String ?? "[]"
        return (try? JSONDecoder().decode([CapturedRequest].self, from: Data(json.utf8))) ?? []
    }

    /// 点击文字正好是 label 的标签（取最里层的元素，点击会冒泡到外层）。
    private static let clickTabScript = """
    const norm = s => (s || '').replace(/\\s+/g, '');
    const els = [...document.querySelectorAll('a, button, span, div, li, p, [role=tab], [role=button]')]
      .filter(e => e.offsetParent !== null && norm(e.innerText) === norm(label));
    const el = els[els.length - 1];
    if (!el) return false;
    el.click();
    return true;
    """

    /// 在网页最开始注入：包装 fetch 和 XMLHttpRequest，记下返回 JSON 的请求（最多 150 条，存在页面内存里）。
    private static let spyScript = """
    (function () {
      if (window.__shiftSpy) return;
      const log = window.__shiftSpy = [];
      const keep = e => {
        try {
          if (typeof e.body === 'string' && e.body.length < 500000 && /^\\s*[\\[{]/.test(e.body)) {
            log.push(e);
            if (log.length > 150) log.shift();
          }
        } catch (_) {}
      };
      const abs = u => { try { return new URL(u, location.href).href; } catch (_) { return String(u); } };
      const origFetch = window.fetch;
      if (origFetch) {
        window.fetch = function (input, init) {
          const url = abs(typeof input === 'string' ? input : (input && input.url) || input);
          const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
          const headers = {};
          try { new Headers((init && init.headers) || (input && input.headers) || {}).forEach((v, k) => headers[k] = v); } catch (_) {}
          const reqBody = init && typeof init.body === 'string' ? init.body : null;
          return origFetch.apply(this, arguments).then(res => {
            try { res.clone().text().then(t => keep({ url, method, headers, reqBody, status: res.status, body: t })); } catch (_) {}
            return res;
          });
        };
      }
      const P = XMLHttpRequest.prototype, open = P.open, send = P.send, setHeader = P.setRequestHeader;
      P.open = function (m, u) { this.__spy = { method: String(m).toUpperCase(), url: abs(u), headers: {} }; return open.apply(this, arguments); };
      P.setRequestHeader = function (k, v) { if (this.__spy) this.__spy.headers[k] = v; return setHeader.apply(this, arguments); };
      P.send = function (b) {
        const s = this.__spy;
        if (s) {
          s.reqBody = typeof b === 'string' ? b : null;
          this.addEventListener('load', () => {
            try {
              const t = (this.responseType === '' || this.responseType === 'text') ? this.responseText
                      : (this.responseType === 'json' ? JSON.stringify(this.response) : '');
              keep(Object.assign({}, s, { status: this.status, body: t }));
            } catch (_) {}
          });
        }
        return send.apply(this, arguments);
      };
    })();
    """

    /// 用记录下来的请求头和内容再发一次请求（同一个页面、同一个登录状态）。
    private static let replayScript = """
    // 单个请求最多等 6 秒，卡住的请求不能把后台时间用完
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 6000);
    if (new URL(url, location.href).origin !== location.origin) return null;
    const init = { method, headers, credentials: 'same-origin', mode: 'same-origin', redirect: 'error', signal: ctrl.signal };
    if (body !== null && method !== 'GET' && method !== 'HEAD') init.body = body;
    let r;
    try { r = await fetch(url, init); } catch (e) { return null; } finally { clearTimeout(timer); }
    if (!r.ok) return null;   // 出错的那一周不要，免得当成「没排班」
    return await r.text();
    """

    /// 等页面里的脚本把内容画出来：连续两次（隔 0.5 秒）内容不变就认为加载完成，最多等 15 秒。
    private func settledHTML(_ webView: WKWebView) async throws -> String {
        var last = ""
        for _ in 0..<30 {
            try await Task.sleep(nanoseconds: 500_000_000)
            let html = (try? await webView.evaluateJavaScript("document.documentElement.outerHTML") as? String) ?? ""
            if !html.isEmpty && (html == last || outOfTime) { last = html; break }
            last = html
        }
        return last
    }

    /// 在登录页填入账号密码并点「登录」。用原生 setter + input 事件，Vue / React 做的页面也能收到输入。
    /// 有图形验证码的网站没法自动登录，会照常提示需要手动登录。
    static let autoLoginScript = """
    if (location.origin !== expectedOrigin) return false;
    const visible = e => e.offsetParent !== null;
    const setValue = (el, v) => {
      const setter = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(el), 'value').set;
      setter.call(el, v);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
    };
    const pwds = [...document.querySelectorAll('input[type=password]')];
    const pwd = pwds.find(visible) || pwds[0];
    if (!pwd || (pwd.form && new URL(pwd.form.action, location.href).origin !== expectedOrigin)) return false;
    const skip = ['hidden', 'password', 'checkbox', 'radio', 'submit', 'button', 'file'];
    const inputs = [...document.querySelectorAll('input')].filter(e => visible(e) && !skip.includes((e.type || '').toLowerCase()));
    // 账号框 = 密码框前面最近的一个输入框
    let user = null;
    for (const e of inputs) if (e.compareDocumentPosition(pwd) & Node.DOCUMENT_POSITION_FOLLOWING) user = e;
    if (user || inputs[0]) setValue(user || inputs[0], u);
    setValue(pwd, p);
    await new Promise(r => setTimeout(r, 300));
    const isLogin = e => /^\\s*(登\\s*录|登\\s*入|立即登录|login|log\\s*in|sign\\s*in|确\\s*定)\\s*$/i.test(e.innerText || e.value || '');
    const buttons = [...document.querySelectorAll('button, input[type=submit], input[type=button], [role=button]')].filter(visible);
    let btn = buttons.find(isLogin) || buttons.find(e => e.matches('button[type=submit], input[type=submit]'));
    if (!btn) {
      const any = [...document.querySelectorAll('a, span, div')].filter(e => visible(e) && isLogin(e));
      btn = any[any.length - 1];  // 取最里层的元素，点击会冒泡到外层按钮
    }
    if (location.origin !== expectedOrigin) return false;
    if (btn && btn.formAction && new URL(btn.formAction, location.href).origin !== expectedOrigin) return false;
    if (pwd.form && new URL(pwd.form.action, location.href).origin !== expectedOrigin) return false;
    if (btn) btn.click();
    else if (pwd.form) (pwd.form.requestSubmit ? pwd.form.requestSubmit() : pwd.form.submit());
    else pwd.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, bubbles: true }));
    return true;
    """

    private func finish(_ error: Error?) {
        guard let c = continuation else { return }
        continuation = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame == false || DutySite.sameOrigin(action.request.url, as: trustedOrigin) else {
            decisionHandler(.cancel)
            finish(URLError(.redirectToNonExistentLocation))
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard DutySite.sameOrigin(webView.url, as: trustedOrigin) else { finish(URLError(.badServerResponse)); return }
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishUnlessRedirect(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishUnlessRedirect(error)
    }

    /// 网页加载中跳转到别的地址时，上一次加载会以「已取消」结束，继续等新的页面
    private func finishUnlessRedirect(_ error: Error) {
        if (error as NSError).domain == NSURLErrorDomain, (error as NSError).code == NSURLErrorCancelled { return }
        finish(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(URLError(.cannotLoadFromNetwork))
    }

    // 网站用浏览器弹窗式的账号密码（HTTP 认证）时，自动填入设置里的用户名密码
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod
        if (method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest),
           !username.isEmpty, !password.isEmpty, challenge.previousFailureCount == 0,
           !challenge.protectionSpace.isProxy(),
           let scheme = challenge.protectionSpace.protocol,
           let target = URL(string: "\(scheme)://\(challenge.protectionSpace.host):\(challenge.protectionSpace.port)"),
           DutySite.sameOrigin(target, as: trustedOrigin) {
            completionHandler(.useCredential, URLCredential(user: username, password: password, persistence: .none))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
