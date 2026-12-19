import UIKit
import WebKit

/// How ChatGPT identifies this device and how the page lays out.
///
/// - mobile: a normal iPhone Safari identity with the mobile layout.
/// - pc: a Mac Safari identity (desktop user agent, macOS platform and
///   hover/fine-pointer media queries) so desktop-only ChatGPT features are
///   offered, while the viewport stays phone-width and injected CSS keeps a
///   single-column layout like the mobile interface.
enum DisplayMode: String, CaseIterable {
    case mobile
    case pc

    var title: String {
        switch self {
        case .mobile: return "Mobile"
        case .pc: return "PC"
        }
    }

    var detail: String {
        switch self {
        case .mobile:
            return "Nhận diện iPhone như Safari trên điện thoại, giao diện mobile gốc của ChatGPT."
        case .pc:
            return "Giả lập trình duyệt Mac để ChatGPT hiển thị và cho phép các chức năng của web PC, nhưng bố cục vẫn một cột như mobile để dễ thao tác trên điện thoại."
        }
    }

    var userAgent: String {
        switch self {
        case .mobile:
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/17.4 Mobile/15E148 Safari/604.1"
        case .pc:
            return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) "
                + "Version/17.4 Safari/605.1.15"
        }
    }
}

final class ViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {

    private enum DefaultsKey {
        static let sessionCookie = "sessionCookie"
        static let displayMode = "displayMode"
        static let settingsButtonX = "settingsButtonX"
        static let settingsButtonY = "settingsButtonY"
    }

    private var webView: WKWebView!
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let settingsButton = UIButton(type: .system)
    private var didAutoPresentSettings = false
    private var panMovedDistance: CGFloat = 0
    private var suppressNextSettingsTap = false

    private var displayMode: DisplayMode {
        get {
            let raw = UserDefaults.standard.string(forKey: DefaultsKey.displayMode) ?? ""
            // Preserve the behaviour this app shipped with (desktop identity,
            // mobile layout) until the user chooses otherwise in Settings.
            return DisplayMode(rawValue: raw) ?? .pc
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.displayMode)
        }
    }

    private var sessionCookie: String {
        UserDefaults.standard.string(forKey: DefaultsKey.sessionCookie) ?? ""
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setUpWebView()
        setUpActivityIndicator()
        setUpSettingsButton()
        applyDisplayMode(reload: false)
        injectSessionCookie { [weak self] in
            self?.loadChatGPT()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The original project referenced a CookieEntryView that was never
        // committed, so a fresh install had no way to enter a token and the
        // target did not compile. Settings now carries that entry point.
        if !didAutoPresentSettings && sessionCookie.isEmpty {
            didAutoPresentSettings = true
            presentSettings()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clampSettingsButtonToSafeArea()
    }

    // MARK: - WebView setup

    private func setUpWebView() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        // Phone-width viewport in both modes. In PC mode the desktop
        // identity comes from the user agent and the injected script, not
        // from widening the layout to a desktop page.
        prefs.preferredContentMode = .mobile
        config.defaultWebpagePreferences = prefs

        webView = WKWebView(frame: .zero, configuration: config)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = .systemBackground
        webView.isOpaque = false
        webView.scrollView.backgroundColor = .systemBackground
        view.addSubview(webView)

        // Keep the whole page, including ChatGPT's own top menu bar, below
        // the notch / Dynamic Island and above the home indicator. The old
        // full-bounds frame put that menu under the notch where it could not
        // be tapped.
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            webView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor)
        ])

        installUserScripts()
    }

    private func setUpActivityIndicator() {
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.hidesWhenStopped = true
        view.addSubview(activityIndicator)
        NSLayoutConstraint.activate([
            activityIndicator.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor)
        ])
        activityIndicator.startAnimating()
    }

    // MARK: - Floating settings button

    private func setUpSettingsButton() {
        let symbolConfig = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        settingsButton.setImage(
            UIImage(systemName: "gearshape.fill", withConfiguration: symbolConfig),
            for: .normal
        )
        settingsButton.tintColor = .label
        settingsButton.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.96)
        settingsButton.layer.cornerRadius = 24
        settingsButton.layer.borderWidth = 0.5
        settingsButton.layer.borderColor = UIColor.separator.cgColor
        settingsButton.layer.shadowColor = UIColor.black.cgColor
        settingsButton.layer.shadowOpacity = 0.22
        settingsButton.layer.shadowRadius = 8
        settingsButton.layer.shadowOffset = CGSize(width: 0, height: 3)
        // Never idle-fade: a faded button drifting under the notch was the
        // reported "menu is hidden and cannot be tapped" problem.
        settingsButton.alpha = 1
        settingsButton.accessibilityLabel = "Cài đặt"
        settingsButton.accessibilityHint = "Chọn chế độ Mobile hoặc PC và quản lý đăng nhập"
        settingsButton.addTarget(self, action: #selector(settingsButtonTapped), for: .touchUpInside)
        settingsButton.addGestureRecognizer(
            UIPanGestureRecognizer(target: self, action: #selector(settingsButtonPanned(_:)))
        )
        settingsButton.frame = CGRect(x: 0, y: 0, width: 48, height: 48)
        view.addSubview(settingsButton)
        positionSettingsButtonInitially()
    }

    private func positionSettingsButtonInitially() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: DefaultsKey.settingsButtonX) != nil,
           defaults.object(forKey: DefaultsKey.settingsButtonY) != nil {
            settingsButton.frame.origin = CGPoint(
                x: CGFloat(defaults.double(forKey: DefaultsKey.settingsButtonX)),
                y: CGFloat(defaults.double(forKey: DefaultsKey.settingsButtonY))
            )
        } else {
            // Below the safe area by construction; layout clamps it again
            // once the real insets are known.
            settingsButton.frame.origin = CGPoint(
                x: view.bounds.width - 60,
                y: view.safeAreaInsets.top + 12
            )
        }
        clampSettingsButtonToSafeArea()
    }

    private func clampSettingsButtonToSafeArea() {
        guard settingsButton.superview != nil, view.bounds.width > 0 else { return }
        let insets = view.safeAreaInsets
        let margin: CGFloat = 12
        let minX = insets.left + margin
        let minY = insets.top + margin
        let maxX = max(minX, view.bounds.width - insets.right - margin - settingsButton.bounds.width)
        let maxY = max(minY, view.bounds.height - insets.bottom - margin - settingsButton.bounds.height)
        var origin = settingsButton.frame.origin
        origin.x = min(max(origin.x, minX), maxX)
        origin.y = min(max(origin.y, minY), maxY)
        settingsButton.frame.origin = origin
        view.bringSubviewToFront(settingsButton)
    }

    @objc private func settingsButtonTapped() {
        if suppressNextSettingsTap {
            suppressNextSettingsTap = false
            return
        }
        presentSettings()
    }

    @objc private func settingsButtonPanned(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: view)
        switch gesture.state {
        case .began:
            panMovedDistance = 0
        case .changed:
            panMovedDistance += abs(translation.x) + abs(translation.y)
            settingsButton.center = CGPoint(
                x: settingsButton.center.x + translation.x,
                y: settingsButton.center.y + translation.y
            )
            gesture.setTranslation(.zero, in: view)
            clampSettingsButtonToSafeArea()
        case .ended, .cancelled:
            if panMovedDistance > 8 {
                suppressNextSettingsTap = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.suppressNextSettingsTap = false
                }
            }
            UserDefaults.standard.set(
                Double(settingsButton.frame.origin.x),
                forKey: DefaultsKey.settingsButtonX
            )
            UserDefaults.standard.set(
                Double(settingsButton.frame.origin.y),
                forKey: DefaultsKey.settingsButtonY
            )
            clampSettingsButtonToSafeArea()
        default:
            break
        }
    }

    // MARK: - Settings

    private func presentSettings() {
        guard presentedViewController == nil else { return }
        let settings = SettingsViewController(
            displayMode: displayMode,
            hasSessionCookie: !sessionCookie.isEmpty,
            onDisplayModeChanged: { [weak self] mode in
                guard let self = self, self.displayMode != mode else { return }
                self.displayMode = mode
                self.applyDisplayMode(reload: true)
            },
            onSaveSessionCookie: { [weak self] token in
                self?.saveSessionCookie(token)
            },
            onClearSessionCookie: { [weak self] in
                self?.clearSessionCookie()
            },
            onReload: { [weak self] in
                self?.webView.reload()
            }
        )
        let navigation = UINavigationController(rootViewController: settings)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigation, animated: true)
    }

    // MARK: - Display mode

    private func applyDisplayMode(reload: Bool) {
        guard isViewLoaded, webView != nil else { return }
        webView.customUserAgent = displayMode.userAgent
        webView.configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        webView.pageZoom = 1.0
        installUserScripts()
        if reload {
            if webView.url != nil {
                webView.reload()
            } else {
                loadChatGPT()
            }
        }
    }

    private func installUserScripts() {
        guard webView != nil else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(
            WKUserScript(
                source: documentStartScript(),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: documentEndScript(),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: true
            )
        )
    }

    private func documentStartScript() -> String {
        return """
        (function () {
          var MODE = '\(displayMode.rawValue)';
          window.__chatGPTWebV15DisplayMode = MODE;
          try {
            localStorage.setItem('sidebar-expanded-state', 'false');
          } catch (e) {}
          if (MODE !== 'pc') { return; }

          // Desktop identity for feature gating, without touching touch
          // support: maxTouchPoints stays real so taps, the composer and
          // voice input keep working on the phone.
          try {
            Object.defineProperty(navigator, 'platform', {
              get: function () { return 'MacIntel'; }
            });
          } catch (e) {}
          try {
            Object.defineProperty(navigator, 'userAgentData', {
              get: function () {
                return {
                  brands: [{ brand: 'Safari', version: '17' }],
                  mobile: false,
                  platform: 'macOS',
                  getHighEntropyValues: function () {
                    return Promise.resolve({
                      architecture: 'arm',
                      bitness: '64',
                      brands: [{ brand: 'Safari', version: '17' }],
                      mobile: false,
                      model: '',
                      platform: 'macOS',
                      platformVersion: '14.4.0',
                      uaFullVersion: '17.4'
                    });
                  },
                  toJSON: function () {
                    return {
                      brands: [{ brand: 'Safari', version: '17' }],
                      mobile: false,
                      platform: 'macOS'
                    };
                  }
                };
              }
            });
          } catch (e) {}

          // Report a mouse-like pointer so desktop controls that are gated
          // on hover / fine pointer are offered. Width queries are left
          // alone on purpose: the layout must stay phone-width.
          try {
            var originalMatchMedia = window.matchMedia.bind(window);
            var desktopQueries = {
              '(hover:hover)': true,
              '(any-hover:hover)': true,
              '(pointer:fine)': true,
              '(any-pointer:fine)': true,
              '(hover:none)': false,
              '(any-hover:none)': false,
              '(pointer:coarse)': false,
              '(any-pointer:coarse)': false
            };
            window.matchMedia = function (query) {
              var normalized = String(query).toLowerCase().replace(/\\s+/g, '');
              if (Object.prototype.hasOwnProperty.call(desktopQueries, normalized)) {
                return {
                  matches: desktopQueries[normalized],
                  media: query,
                  onchange: null,
                  addListener: function () {},
                  removeListener: function () {},
                  addEventListener: function () {},
                  removeEventListener: function () {},
                  dispatchEvent: function () { return false; }
                };
              }
              return originalMatchMedia(query);
            };
          } catch (e) {}
        })();
        """
    }

    private func documentEndScript() -> String {
        return """
        (function () {
          var MODE = '\(displayMode.rawValue)';

          function fixViewport() {
            var meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
              meta = document.createElement('meta');
              meta.name = 'viewport';
              document.head.appendChild(meta);
            }
            meta.content = 'width=device-width, initial-scale=1.0, viewport-fit=cover';
          }

          function applyLayout() {
            if (!document.head) { return; }
            fixViewport();
            var style = document.getElementById('chatgptwebv15-layout');
            if (!style) {
              style = document.createElement('style');
              style.id = 'chatgptwebv15-layout';
              document.head.appendChild(style);
            }
            var css = ''
              + 'html,body{width:100%!important;max-width:100vw!important;overflow-x:hidden!important;}'
              + 'main{width:100%!important;max-width:100%!important;min-width:0!important;'
              + 'margin-left:0!important;margin-right:0!important;}'
              + 'form{max-width:100%!important;}'
              + '[role="dialog"]{max-width:calc(100vw - 16px)!important;}'
              + 'pre,table{display:block;max-width:100%;overflow-x:auto;}'
              + 'img,video{max-width:100%;}';
            if (MODE === 'pc') {
              // Desktop features, mobile shape: one column, composer and
              // panels constrained to the phone width, wide content such
              // as code and tables scrolls sideways instead of widening
              // the whole page.
              css += ''
                + 'body>div{width:100%!important;max-width:100vw!important;}'
                + 'header{max-width:100vw!important;}'
                + 'textarea{max-width:100%!important;}'
                + '[class*="max-w-"]{max-width:100%!important;}';
            }
            if (style.textContent !== css) { style.textContent = css; }
          }

          function bindVoiceButton() {
            try {
              var voiceBtn = document.querySelector('[aria-label="Hold to speak"]');
              var micBtn = document.querySelector('[aria-label="Start voice input"]');
              if (voiceBtn && micBtn && !voiceBtn.dataset.chatgptwebv15VoiceBound) {
                voiceBtn.dataset.chatgptwebv15VoiceBound = '1';
                voiceBtn.addEventListener('mousedown', function () { micBtn.click(); });
                voiceBtn.addEventListener('touchstart', function () { micBtn.click(); }, { passive: true });
              }
            } catch (e) {}
          }

          applyLayout();
          bindVoiceButton();
          var observer = new MutationObserver(function () {
            applyLayout();
            bindVoiceButton();
          });
          if (document.documentElement) {
            observer.observe(document.documentElement, { childList: true, subtree: true });
          }
        })();
        """
    }

    // MARK: - Session cookie

    /// Accepts a bare token value, `name=value`, or a pasted cookie header
    /// that may contain the chunked `.0` / `.1` session cookies.
    private func parsedSessionCookies(from rawValue: String) -> [(name: String, value: String)] {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let prefix = "__Secure-next-auth.session-token"
        if trimmed.contains(prefix) && trimmed.contains("=") {
            var pairs: [(name: String, value: String)] = []
            for part in trimmed.split(separator: ";") {
                let piece = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard let separator = piece.firstIndex(of: "=") else { continue }
                let name = String(piece[..<separator])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let value = String(piece[piece.index(after: separator)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if name.hasPrefix(prefix) && !value.isEmpty {
                    pairs.append((name: name, value: value))
                }
            }
            if !pairs.isEmpty { return pairs }
        }
        return [(name: prefix, value: trimmed)]
    }

    private func injectSessionCookie(completion: @escaping () -> Void) {
        let pairs = parsedSessionCookies(from: sessionCookie)
        guard !pairs.isEmpty else {
            completion()
            return
        }
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        for domain in ["chatgpt.com", "chat.openai.com"] {
            for pair in pairs {
                guard let cookie = HTTPCookie(properties: [
                    .domain: domain,
                    .path: "/",
                    .name: pair.name,
                    .value: pair.value,
                    .secure: "TRUE",
                    .expires: NSDate(timeIntervalSinceNow: 60 * 60 * 24 * 30)
                ]) else { continue }
                group.enter()
                cookieStore.setCookie(cookie) {
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            completion()
        }
    }

    private func saveSessionCookie(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: DefaultsKey.sessionCookie)
        injectSessionCookie { [weak self] in
            self?.loadChatGPT()
        }
    }

    private func clearSessionCookie() {
        UserDefaults.standard.removeObject(forKey: DefaultsKey.sessionCookie)
        let cookieStore = webView.configuration.websiteDataStore.httpCookieStore
        cookieStore.getAllCookies { [weak self] cookies in
            let group = DispatchGroup()
            for cookie in cookies
            where cookie.name.hasPrefix("__Secure-next-auth.session-token") {
                group.enter()
                cookieStore.delete(cookie) {
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                self?.loadChatGPT()
            }
        }
    }

    private func loadChatGPT() {
        guard let url = URL(string: "https://chatgpt.com/") else { return }
        let request = URLRequest(
            url: url,
            cachePolicy: .reloadRevalidatingCacheData,
            timeoutInterval: 30
        )
        webView.load(request)
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        preferences.allowsContentJavaScript = true
        preferences.preferredContentMode = .mobile

        if navigationAction.navigationType == .linkActivated,
           let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           !isChatGPTRelatedHost(url.host) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel, preferences)
            return
        }
        decisionHandler(.allow, preferences)
    }

    private func isChatGPTRelatedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        let allowedSuffixes = [
            "chatgpt.com",
            "openai.com",
            "auth0.com",
            "google.com",
            "apple.com",
            "microsoftonline.com",
            "live.com"
        ]
        return allowedSuffixes.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        activityIndicator.stopAnimating()
        view.bringSubviewToFront(settingsButton)
    }

    func webView(
        _ webView: WKWebView,
        didFail navigation: WKNavigation!,
        withError error: Error
    ) {
        activityIndicator.stopAnimating()
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        activityIndicator.stopAnimating()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: "ChatGPT", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler()
        })
        present(alert, animated: true)
    }

    @available(iOS 15.0, *)
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }
}
