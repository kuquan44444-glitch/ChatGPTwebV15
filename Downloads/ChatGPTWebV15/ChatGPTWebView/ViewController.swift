import UIKit
import WebKit

/// How ChatGPT identifies this device and how the page lays out.
///
/// - mobile: a normal iPhone Safari identity with the mobile layout.
/// - pc: a Mac Safari identity (desktop user agent, macOS platform and
///   hover/fine-pointer media queries) so desktop-only ChatGPT features such
///   as Dot are offered, while the viewport stays phone-width and injected
///   CSS keeps a single-column layout like the mobile interface.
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
            return "Giả lập trình duyệt Mac để ChatGPT hiển thị và cho phép các chức năng của web PC như Dot, nhưng bố cục vẫn một cột như mobile để dễ thao tác trên điện thoại."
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

enum AppearanceMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return "Hệ thống"
        case .light: return "Sáng"
        case .dark: return "Tối"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}


/// One signed-in identity. Each account gets its own website data store
/// (cookies, local storage, cache) so switching accounts never signs the
/// previous account out, like separate browser profiles.
struct AccountProfile: Codable, Equatable {
    var id: String
    var name: String
    var isDefault: Bool
}

final class ViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
    WKScriptMessageHandler {

    private enum DefaultsKey {
        static let sessionCookie = "sessionCookie"
        static let displayMode = "displayMode"
        static let appearanceMode = "appearanceMode"
        static let lightMode = "lightMode"
        static let visibleTurns = "visibleTurns"
        static let keepConnection = "keepConnection"
        static let fontScale = "fontScale"
        static let accounts = "accounts"
        static let currentAccountID = "currentAccountID"
        static let lastURL = "lastURL"
        static let lastAccountID = "lastAccountID"
        static let draftText = "draftText"
        static let draftURL = "draftURL"
        static let scrollY = "scrollY"
        static let scrollURL = "scrollURL"
        static let settingsButtonX = "settingsButtonX"
        static let settingsButtonY = "settingsButtonY"
    }

    private var webView: WKWebView!
    private let activityIndicator = UIActivityIndicatorView(style: .large)
    private let settingsButton = UIButton(type: .system)
    private var didAutoPresentSettings = false
    private var didRestoreSavedState = false
    private var panMovedDistance: CGFloat = 0
    private var suppressNextSettingsTap = false
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var backgroundEndWorkItem: DispatchWorkItem?
    /// Non-persistent stores for extra accounts on iOS below 17, kept alive
    /// for the app session so switching back does not lose the login.
    private var fallbackStores: [String: WKWebsiteDataStore] = [:]

    // MARK: - Stored settings

    private var displayMode: DisplayMode {
        get {
            let raw = UserDefaults.standard.string(forKey: DefaultsKey.displayMode) ?? ""
            return DisplayMode(rawValue: raw) ?? .pc
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.displayMode) }
    }

    private var appearanceMode: AppearanceMode {
        get {
            let raw = UserDefaults.standard.string(forKey: DefaultsKey.appearanceMode) ?? ""
            return AppearanceMode(rawValue: raw) ?? .system
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.appearanceMode) }
    }


    private var lightModeEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: DefaultsKey.lightMode) == nil { return true }
            return UserDefaults.standard.bool(forKey: DefaultsKey.lightMode)
        }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.lightMode) }
    }

    private var visibleTurns: Int {
        get {
            let value = UserDefaults.standard.integer(forKey: DefaultsKey.visibleTurns)
            return value == 0 ? 20 : value
        }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.visibleTurns) }
    }

    private var keepConnectionEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: DefaultsKey.keepConnection) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: DefaultsKey.keepConnection)
        }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.keepConnection) }
    }

    private var fontScale: Double {
        get {
            let value = UserDefaults.standard.double(forKey: DefaultsKey.fontScale)
            return value == 0 ? 1.0 : value
        }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.fontScale) }
    }

    // MARK: - Accounts

    private var accounts: [AccountProfile] {
        get {
            if let data = UserDefaults.standard.data(forKey: DefaultsKey.accounts),
               let decoded = try? JSONDecoder().decode([AccountProfile].self, from: data),
               !decoded.isEmpty {
                return decoded
            }
            return [AccountProfile(id: "default", name: "Tài khoản chính", isDefault: true)]
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: DefaultsKey.accounts)
            }
        }
    }

    private var currentAccountID: String {
        get {
            UserDefaults.standard.string(forKey: DefaultsKey.currentAccountID) ?? "default"
        }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.currentAccountID) }
    }

    private var currentAccount: AccountProfile {
        accounts.first(where: { $0.id == currentAccountID }) ?? accounts[0]
    }

    private var lastURLKey: String {
        DefaultsKey.lastURL + "." + currentAccountID
    }

    private var draftTextKey: String {
        DefaultsKey.draftText + "." + currentAccountID
    }

    private var draftURLKey: String {
        DefaultsKey.draftURL + "." + currentAccountID
    }

    private var scrollYKey: String {
        DefaultsKey.scrollY + "." + currentAccountID
    }

    private var scrollURLKey: String {
        DefaultsKey.scrollURL + "." + currentAccountID
    }

    private func dataStore(for account: AccountProfile) -> WKWebsiteDataStore {
        if account.isDefault {
            // The original store, so the existing login is preserved.
            return .default()
        }
        if #available(iOS 17.0, *), let uuid = UUID(uuidString: account.id) {
            // Persistent per-account profile: cookies and storage survive
            // app restarts and never mix with the other accounts.
            return WKWebsiteDataStore(forIdentifier: uuid)
        }
        if let existing = fallbackStores[account.id] { return existing }
        let store = WKWebsiteDataStore.nonPersistent()
        fallbackStores[account.id] = store
        return store
    }

    private var sessionCookie: String {
        let account = currentAccount
        if account.isDefault {
            return UserDefaults.standard.string(forKey: DefaultsKey.sessionCookie) ?? ""
        }
        return UserDefaults.standard.string(
            forKey: DefaultsKey.sessionCookie + "." + account.id) ?? ""
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        applyAppearance()
        setUpWebView()
        setUpActivityIndicator()
        setUpSettingsButton()
        observeAppLifecycle()
        applyDisplayMode(reload: false)
        injectSessionCookie { [weak self] in
            self?.loadInitialPage()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didAutoPresentSettings && sessionCookie.isEmpty
            && UserDefaults.standard.string(forKey: DefaultsKey.lastURL) == nil {
            didAutoPresentSettings = true
            presentSettings()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        clampSettingsButtonToSafeArea()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // Shed the in-memory web cache instead of letting iOS kill the web
        // process; the page, login and scroll position stay untouched.
        webView?.configuration.websiteDataStore.removeData(
            ofTypes: [WKWebsiteDataTypeMemoryCache],
            modifiedSince: .distantPast
        ) {}
        evaluatePageSettings()
    }

    private func observeAppLifecycle() {
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(appDidEnterBackground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(
            self, selector: #selector(appWillEnterForeground),
            name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    /// iOS suspends web apps in the background and may kill the web process
    /// under memory pressure; no setting can keep it running indefinitely.
    /// What we can do: save URL/draft/scroll, ask iOS for a short grace
    /// period so a streaming reply can finish, and on return reuse the
    /// still-alive page without reloading.
    @objc private func appDidEnterBackground() {
        savePageState()
        guard keepConnectionEnabled else { return }
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(
            withName: "ChatGPTWebV15KeepConnection"
        ) { [weak self] in
            self?.endBackgroundTask()
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.endBackgroundTask()
        }
        backgroundEndWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: workItem)
    }

    @objc private func appWillEnterForeground() {
        backgroundEndWorkItem?.cancel()
        backgroundEndWorkItem = nil
        endBackgroundTask()
        guard webView != nil else { return }
        // Heartbeat: only reload if the web process actually died while
        // away. A live page is left exactly as it was, no reconnect flash.
        webView.evaluateJavaScript("document.readyState") { [weak self] result, error in
            guard let self = self else { return }
            if error != nil || result == nil {
                self.didRestoreSavedState = false
                self.loadInitialPage()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func savePageState() {
        guard webView != nil else { return }
        let key = lastURLKey
        let draftKey = draftTextKey
        let draftPageKey = draftURLKey
        let scrollKey = scrollYKey
        let scrollPageKey = scrollURLKey
        if let url = webView.url?.absoluteString {
            UserDefaults.standard.set(url, forKey: key)
            UserDefaults.standard.set(url, forKey: DefaultsKey.lastURL)
        }
        webView.evaluateJavaScript(
            "window.__cgptSnapshotState ? window.__cgptSnapshotState() : null"
        ) { result, _ in
            guard let dict = result as? [String: Any] else { return }
            let defaults = UserDefaults.standard
            if let url = dict["url"] as? String {
                defaults.set(url, forKey: key)
                defaults.set(url, forKey: DefaultsKey.lastURL)
            }
            if let draft = dict["draft"] as? String {
                defaults.set(draft, forKey: draftKey)
                defaults.set(dict["url"] as? String, forKey: draftPageKey)
            }
            if let scrollY = dict["scrollY"] as? Double {
                defaults.set(scrollY, forKey: scrollKey)
                defaults.set(dict["url"] as? String, forKey: scrollPageKey)
            }
        }
    }

    // MARK: - WebView setup

    private func setUpWebView() {
        webView = makeWebView(store: dataStore(for: currentAccount))
        view.addSubview(webView)
        pinWebViewToSafeArea()
        installUserScripts()
    }

    private func makeWebView(store: WKWebsiteDataStore) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.suppressesIncrementalRendering = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = true

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        prefs.preferredContentMode = .mobile
        config.defaultWebpagePreferences = prefs

        config.userContentController.add(
            WeakScriptMessageHandler(delegate: self),
            name: "chatGPTWebV15"
        )

        let newWebView = WKWebView(frame: .zero, configuration: config)
        newWebView.translatesAutoresizingMaskIntoConstraints = false
        newWebView.navigationDelegate = self
        newWebView.uiDelegate = self
        newWebView.allowsBackForwardNavigationGestures = true
        newWebView.backgroundColor = .systemBackground
        newWebView.scrollView.backgroundColor = .systemBackground
        newWebView.scrollView.contentInsetAdjustmentBehavior = .never
        newWebView.scrollView.decelerationRate = .normal
        return newWebView
    }

    private func pinWebViewToSafeArea() {
        // Keep the whole page, including ChatGPT's own top menu bar, below
        // the notch / Dynamic Island and above the home indicator.
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            webView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor)
        ])
    }

    private func recreateWebViewForCurrentAccount(saveState: Bool = true, openLogin: Bool = false) {
        if saveState { savePageState() }
        let oldWebView = webView
        webView = makeWebView(store: dataStore(for: currentAccount))
        view.addSubview(webView)
        pinWebViewToSafeArea()
        oldWebView?.removeFromSuperview()
        view.bringSubviewToFront(activityIndicator)
        view.bringSubviewToFront(settingsButton)
        activityIndicator.startAnimating()
        didRestoreSavedState = false
        applyDisplayMode(reload: false)
        injectSessionCookie { [weak self] in
            guard let self = self else { return }
            if openLogin {
                self.loadLoginPage()
            } else {
                self.loadInitialPage()
            }
        }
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
        settingsButton.alpha = 1
        settingsButton.accessibilityLabel = "Cài đặt"
        settingsButton.accessibilityHint = "Tài khoản, chế độ Mobile hoặc PC, giao diện và bộ nhớ đệm"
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
        let state = SettingsState(
            displayMode: displayMode,
            appearanceMode: appearanceMode,
            lightModeEnabled: lightModeEnabled,
            visibleTurns: visibleTurns,
            keepConnectionEnabled: keepConnectionEnabled,
            fontScale: fontScale,
            accounts: accounts,
            currentAccountID: currentAccountID,
            hasSessionCookie: !sessionCookie.isEmpty,
            multiAccountPersistent: {
                if #available(iOS 17.0, *) { return true }
                return false
            }()
        )
        let callbacks = SettingsCallbacks(
            onDisplayModeChanged: { [weak self] mode in
                guard let self = self, self.displayMode != mode else { return }
                self.displayMode = mode
                self.applyDisplayMode(reload: true)
            },
            onAppearanceChanged: { [weak self] mode in
                guard let self = self else { return }
                self.appearanceMode = mode
                self.applyAppearance()
                self.applyAppearanceToPageAndReload()
            },
            onLightModeChanged: { [weak self] enabled, turns in
                guard let self = self else { return }
                self.lightModeEnabled = enabled
                self.visibleTurns = turns
                self.refreshPageSettings()
            },
            onKeepConnectionChanged: { [weak self] enabled in
                self?.keepConnectionEnabled = enabled
            },
            onFontScaleChanged: { [weak self] scale in
                guard let self = self else { return }
                self.fontScale = scale
                self.refreshPageSettings()
            },
            onSwitchAccount: { [weak self] accountID in
                self?.switchAccount(to: accountID)
            },
            onAddAccount: { [weak self] name in
                self?.addAccount(name: name)
            },
            onDeleteAccount: { [weak self] accountID in
                self?.deleteAccount(accountID)
            },
            onRequestCacheSize: { [weak self] completion in
                self?.cacheSizeText(completion: completion)
            },
            onClearCache: { [weak self] completion in
                self?.clearCache(completion: completion)
            },
            onSaveSessionCookie: { [weak self] token in
                self?.saveSessionCookie(token)
            },
            onClearSessionCookie: { [weak self] in
                self?.clearSessionCookie()
            },
            onReload: { [weak self] in
                self?.webView.reload()
            },
            onHome: { [weak self] in
                self?.loadChatGPT()
            },
            onDiagnose: { [weak self] completion in
                guard let self = self else { completion(""); return }
                let infoScript = "(function(){var f=[];try{for(var i=0;i<window.frames.length;i++){try{f.push(window.frames[i].location.href)}catch(e){f.push('cross-origin')}}}catch(e){}var cs='';try{cs=getComputedStyle(document.body).backgroundColor}catch(e){}var th='';try{th=localStorage.getItem('theme')}catch(e){}function bg(sel){try{var el=document.querySelector(sel);return el?getComputedStyle(el).backgroundColor:'none'}catch(e){return 'err'}}function themeKeys(){try{var out=[];for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i);if(k&&/theme|appearance|color/i.test(k))out.push(k+'='+String(localStorage.getItem(k)).slice(0,40))}return '['+out.join(' | ')+']'}catch(e){return 'err'}}function centre(){try{var el=document.elementFromPoint(window.innerWidth/2,window.innerHeight/2);if(!el)return 'none';var cs=getComputedStyle(el);return el.tagName+'.'+String(el.className).slice(0,60)+' bg='+cs.backgroundColor+' color='+cs.color}catch(e){return 'err'}}function btns(){var out=[];var ns=document.querySelectorAll('button,a');for(var i=0;i<ns.length&&out.length<12;i++){var r=ns[i].getBoundingClientRect();if(r.top<140&&r.width>0){out.push((ns[i].getAttribute('aria-label')||ns[i].textContent||'').trim().slice(0,20)+'@'+Math.round(r.left)+','+Math.round(r.top)+','+Math.round(r.width)+'x'+Math.round(r.height))}}return out.join(' | ')}return 'url='+location.href+' ready='+document.readyState+' installed='+!!window.__cgptInstalled+' frames='+window.frames.length+' ['+f.join(' | ')+'] appearance='+(window.__cgptAppearance||'none')+' htmlClass='+document.documentElement.className+' themeLS='+th+' bodyBg='+cs+' mainBg='+bg('main')+' formBg='+bg('form')+' composerBg='+bg('[contenteditable=true]')+' scripts=dot:'+!!window.__cgptDotInstalled+',big:'+!!window.__cgptInstalled+',app:'+(window.__cgptAppearance||'none')+' themeKeys='+themeKeys()+' centre='+centre()+' topBtns=['+btns()+']';})()"
                self.webView.evaluateJavaScript(infoScript) { info, _ in
                    let header = info as? String ?? "no-info"
                    self.webView.evaluateJavaScript(self.dotScript()) { dotResult, _ in
                      let dotNote = "dotStatus=" +
                        ((dotResult as? String) ?? "none") + "\n"
                      self.webView.evaluateJavaScript(self.documentEndScript()) { injectResult, injectError in
                        var injectNote = injectError.map {
                            "injectError=" + $0.localizedDescription + "\n"
                        } ?? ""
                        if let status = injectResult as? String {
                            injectNote += "injectStatus=" + status + "\n"
                        }

                        self.webView.evaluateJavaScript(
                            "window.__cgptDiagnose ? window.__cgptDiagnose() : 'still-no-diagnostic'"
                        ) { result, _ in
                            completion(header + "\n" + dotNote + injectNote +
                                (result as? String ?? "không đọc được"))
                        }
                      }
                    }
                }
            }
        )
        let settings = SettingsViewController(state: state, callbacks: callbacks)
        let navigation = UINavigationController(rootViewController: settings)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigation, animated: true)
    }

    private func applyAppearance() {
        overrideUserInterfaceStyle = appearanceMode.interfaceStyle
        view.window?.overrideUserInterfaceStyle = appearanceMode.interfaceStyle
        view.backgroundColor = .systemBackground
    }

    private func applyAppearanceToPageAndReload() {
        installUserScripts()
        let script: String
        switch appearanceMode {
        case .dark:
            script = "try{localStorage.setItem('theme','dark');}catch(e){}"
                + "document.documentElement.classList.add('dark');"
        case .light:
            script = "try{localStorage.setItem('theme','light');}catch(e){}"
                + "document.documentElement.classList.remove('dark');"
        case .system:
            script = "try{localStorage.removeItem('theme');}catch(e){}"
        }
        webView.evaluateJavaScript(appearanceScript()) { [weak self] _, _ in
            self?.webView.evaluateJavaScript(script) { [weak self] _, _ in
                self?.webView.reload()
            }
        }
    }

    // MARK: - Account actions

    private func switchAccount(to accountID: String) {
        guard accountID != currentAccountID,
              accounts.contains(where: { $0.id == accountID }) else { return }
        savePageState()
        currentAccountID = accountID
        recreateWebViewForCurrentAccount(saveState: false)
    }

    private func addAccount(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let profile = AccountProfile(
            id: UUID().uuidString,
            name: trimmed.isEmpty ? "Tài khoản \(accounts.count + 1)" : trimmed,
            isDefault: false
        )
        savePageState()
        accounts = accounts + [profile]
        currentAccountID = profile.id
        recreateWebViewForCurrentAccount(saveState: false, openLogin: true)
    }

    private func deleteAccount(_ accountID: String) {
        guard accountID != currentAccountID,
              let profile = accounts.first(where: { $0.id == accountID }),
              !profile.isDefault else { return }
        accounts = accounts.filter { $0.id != accountID }
        UserDefaults.standard.removeObject(
            forKey: DefaultsKey.sessionCookie + "." + accountID)
        for baseKey in [DefaultsKey.lastURL, DefaultsKey.draftText,
                        DefaultsKey.draftURL, DefaultsKey.scrollY,
                        DefaultsKey.scrollURL] {
            UserDefaults.standard.removeObject(forKey: baseKey + "." + accountID)
        }
        fallbackStores.removeValue(forKey: accountID)
        if #available(iOS 17.0, *), let uuid = UUID(uuidString: accountID) {
            WKWebsiteDataStore.remove(forIdentifier: uuid) { _ in }
        }
    }

    // MARK: - Cache

    private func cacheSizeText(completion: @escaping (String) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let fileManager = FileManager.default
            var total: Int64 = 0
            let roots: [URL] = [
                fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first?
                    .appendingPathComponent("WebKit"),
                fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ].compactMap { $0 }
            for root in roots {
                guard let enumerator = fileManager.enumerator(
                    at: root,
                    includingPropertiesForKeys: [.fileSizeKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for case let fileURL as URL in enumerator {
                    let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    total += Int64(size)
                }
            }
            let formatter = ByteCountFormatter()
            formatter.allowedUnits = [.useMB, .useKB]
            formatter.countStyle = .file
            let text = formatter.string(fromByteCount: total)
            DispatchQueue.main.async { completion(text) }
        }
    }

    /// Clears cached files only. Cookies and local storage stay, so every
    /// account remains signed in.
    private func clearCache(completion: @escaping (String) -> Void) {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
            WKWebsiteDataTypeServiceWorkerRegistrations
        ]
        let group = DispatchGroup()
        for account in accounts {
            group.enter()
            dataStore(for: account).removeData(
                ofTypes: types,
                modifiedSince: .distantPast
            ) {
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            self?.webView.reload()
            self?.cacheSizeText(completion: completion)
        }
    }

    // MARK: - Display mode and page settings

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

    private func pageSettingsJSON() -> String {
        let dict: [String: Any] = [
            "mode": displayMode.rawValue,
            "appearance": appearanceMode.rawValue,
            "light": lightModeEnabled,
            "visibleTurns": visibleTurns,
            "fontScale": fontScale
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let json = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return json
    }

    private func evaluatePageSettings() {
        guard webView != nil else { return }
        webView.evaluateJavaScript(
            "window.__cgptApplySettings && window.__cgptApplySettings(\(pageSettingsJSON()));",
            completionHandler: nil
        )
    }

    /// Reinstall scripts for the next page load and apply to the live page
    /// immediately, without a reload.
    private func refreshPageSettings() {
        installUserScripts()
        evaluatePageSettings()
    }

    private func installUserScripts() {
        guard webView != nil else { return }
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(
            WKUserScript(
                source: documentStartScript(),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: documentEndScript(),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: dotScript(),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: appearanceScript(),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: appearanceScript(),
                injectionTime: .atDocumentEnd,
                forMainFrameOnly: false
            )
        )
    }

    /// Standalone Dot centring. Kept separate from the large page script:
    /// on device the large script throws in WebKit before defining its
    /// diagnostic, which also blocked Dot centring. This small script
    /// has no dependencies and reports its own status.
    private func dotScript() -> String {
        return """
        (function () {
          try {
            if (window.__cgptDotInstalled) {
              if (window.__cgptDotApply) { window.__cgptDotApply(); }
              return 'already';
            }
            window.__cgptDotInstalled = true;
            var pill = null;
            var avatar = null;
            function rect(el) { return el.getBoundingClientRect(); }
            function panelOpen() {
              var nodes = document.querySelectorAll(
                '[role="dialog"], aside');
              for (var i = 0; i < nodes.length; i++) {
                var r = rect(nodes[i]);
                if (r.width >= 200 && r.height >= 200 &&
                    r.left < window.innerWidth && r.right > 0) {
                  var t = nodes[i].textContent || '';
                  if (t.indexOf('Hoạt động') !== -1 ||
                      t.indexOf('Tệp') !== -1) { return true; }
                }
              }
              return false;
            }
            function container(el, maxW, maxH) {
              var best = el;
              var node = el.parentElement;
              var depth = 0;
              while (node && depth < 4) {
                var r = rect(node);
                if (r.width > maxW || r.height > maxH) { break; }
                var controls = node.querySelectorAll('button, a').length;
                if (controls > 2) { break; }
                best = node;
                node = node.parentElement;
                depth += 1;
              }
              return best;
            }
            function findPill() {
              if (pill && pill.isConnected) { return pill; }
              var nodes = document.querySelectorAll(
                'button, a, span, div');
              for (var i = 0; i < nodes.length; i++) {
                var el = nodes[i];
                if (el.children.length > 2) { continue; }
                var text = (el.textContent || '').trim();
                if (!/^Dot\\s*[\\u203a>]?$/.test(text)) { continue; }
                var r = rect(el);
                if (r.top > 220 || r.width < 30 || r.width > 220 ||
                    r.height < 20 || r.height > 80) { continue; }
                pill = container(el, 240, 90);
                return pill;
              }
              return null;
            }
            function findAvatar(p) {
              if (avatar && avatar.isConnected) { return avatar; }
              var pr = rect(p);
              var nodes = document.querySelectorAll(
                'img, svg, canvas, video, [class*="avatar" i]');
              var best = null;
              var bestScore = 1e9;
              for (var i = 0; i < nodes.length; i++) {
                var el = nodes[i];
                var r = rect(el);
                if (r.width < 40 || r.height < 40 || r.width > 140 ||
                    r.height > 140 || r.top > 260) { continue; }
                var btn = el.closest ? el.closest('button, a') : null;
                if (btn && btn.getAttribute('aria-label')) { continue; }
                var score = Math.abs((r.top + r.height / 2) -
                  (pr.top + pr.height / 2)) * 3 +
                  Math.abs(r.left - pr.left) - r.width;
                if (score < bestScore) { bestScore = score; best = el; }
              }
              if (best) { avatar = container(best, 160, 160); }
              return avatar;
            }
            function pin(el) {
              if (!el) { return; }
              var r = rect(el);
              if (r.width === 0) { return; }
              var top = el.dataset.cgptDotTop;
              if (!top) {
                top = String(Math.round(r.top));
                el.dataset.cgptDotTop = top;
              }
              el.style.setProperty('position', 'fixed', 'important');
              el.style.setProperty('left',
                'calc(50% - ' + (r.width / 2) + 'px)', 'important');
              el.style.setProperty('top', top + 'px', 'important');
              el.style.setProperty('transform', 'none', 'important');
              el.style.setProperty('z-index', '9999', 'important');
              el.dataset.cgptCentered = '1';
            }
            function unpin(el) {
              if (!el) { return; }
              ['position', 'left', 'top', 'transform', 'z-index']
                .forEach(function (k) { el.style.removeProperty(k); });
              delete el.dataset.cgptCentered;
              delete el.dataset.cgptDotTop;
            }
            function apply() {
              try {
                if (panelOpen()) { unpin(pill); unpin(avatar); return; }
                var p = findPill();
                if (!p) { return; }
                pin(p);
                pin(findAvatar(p));
              } catch (e) {
                window.__cgptDotError =
                  String(e && e.message ? e.message : e);
              }
            }
            window.__cgptDotApply = apply;
            window.__cgptDiagnose = function () {
              function describe(el) {
                if (!el) { return 'none'; }
                var r = rect(el);
                return el.tagName + ' rect=' +
                  [r.left, r.top, r.width, r.height]
                    .map(function (v) { return Math.round(v); })
                    .join(',') + ' centered=' +
                  (el.dataset.cgptCentered || 'no');
              }
              return 'innerWidth=' + window.innerWidth +
                '\\ndotError=' + (window.__cgptDotError || 'none') +
                '\\npanelOpen=' + panelOpen() +
                '\\npill: ' + describe(pill) +
                '\\navatar: ' + describe(avatar);
            };
            var timer = null;
            function schedule() {
              if (timer) { return; }
              timer = setTimeout(function () { timer = null; apply(); },
                300);
            }
            if (document.body) {
              new MutationObserver(schedule).observe(document.body,
                { childList: true, subtree: true });
            }
            window.addEventListener('resize', schedule);
            apply();
            return 'ok';
          } catch (e) {
            return 'ERR:' + String(e && e.message ? e.message : e);
          }
        })();
        """
    }

    /// Standalone appearance enforcement, separate from the large page
    /// script (which throws in WebKit on device) and from the locked
    /// Dot script. Runs at document start and end, on load finish and
    /// on every Settings change, so light/dark reaches the chat itself
    /// and not only the Settings sheet.
    private func appearanceScript() -> String {
        return """
        (function () {
          try {
            var APPEARANCE = '\(appearanceMode.rawValue)';
            window.__cgptAppearance = APPEARANCE;
            // The Dot avatar canvas paints its own black background,
            // so CSS transparency is not enough: force an alpha
            // drawing buffer and a transparent clear colour in the
            // orbit frame, before its own scripts create the canvas.
            if (location.pathname.indexOf('orbit-renderer') !== -1 &&
                !window.__cgptOrbitPatched) {
              window.__cgptOrbitPatched = true;
              var origGetContext =
                HTMLCanvasElement.prototype.getContext;
              HTMLCanvasElement.prototype.getContext = function (type,
                  attrs) {
                if (type && type.indexOf('webgl') !== -1) {
                  attrs = attrs || {};
                  attrs.alpha = true;
                  attrs.premultipliedAlpha = false;
                }
                return origGetContext.call(this, type, attrs);
              };
              ['WebGLRenderingContext', 'WebGL2RenderingContext']
                .forEach(function (name) {
                  var proto = window[name] && window[name].prototype;
                  if (!proto || proto.__cgptClearPatched) { return; }
                  proto.__cgptClearPatched = true;
                  var origClearColor = proto.clearColor;
                  proto.clearColor = function (r, g, b, a) {
                    return origClearColor.call(this, 0, 0, 0, 0);
                  };
                });
            }
            function apply() {
              try {
                var dark = APPEARANCE === 'dark' ||
                  (APPEARANCE !== 'light' &&
                   window.matchMedia &&
                   window.matchMedia('(prefers-color-scheme: dark)')
                     .matches);
                try {
                  if (APPEARANCE === 'dark' || APPEARANCE === 'light') {
                    localStorage.setItem('theme', APPEARANCE);
                    // Also flip the web app's own theme setting,
                    // whatever key it stores it under, so ChatGPT
                    // itself renders the chosen appearance.
                    for (var i = 0; i < localStorage.length; i++) {
                      var key = localStorage.key(i);
                      if (!key || key === 'theme') { continue; }
                      if (!/theme|appearance|color-?mode/i.test(key)) {
                        continue;
                      }
                      var value = localStorage.getItem(key);
                      if (value === 'light' || value === 'dark' ||
                          value === 'system') {
                        localStorage.setItem(key, APPEARANCE);
                      }
                    }
                  } else {
                    localStorage.removeItem('theme');
                  }
                } catch (e) {}
                var root = document.documentElement;
                if (!root) { return; }
                root.classList.toggle('dark', dark);
                root.classList.toggle('light', !dark);
                root.dataset.theme = dark ? 'dark' : 'light';
                root.style.setProperty('color-scheme',
                  dark ? 'dark' : 'light', 'important');
                if (document.body) {
                  document.body.classList.toggle('dark', dark);
                  document.body.classList.toggle('light', !dark);
                }
                // The Dot avatar is an orbit-renderer iframe with a
                // black background; centred over a light chat it shows
                // as a black square. Make that frame transparent so
                // only the cloud shows, in both appearances.
                var style = document.getElementById('cgpt-orbit');
                if (!style && document.head) {
                  style = document.createElement('style');
                  style.id = 'cgpt-orbit';
                  document.head.appendChild(style);
                }
                if (style) {
                  // Absolute black-square removal: the orbit canvas
                  // is opaque black around a white cloud. Screen
                  // blending makes black transparent on dark;
                  // invert + multiply makes the frame transparent
                  // on light. A soft ellipse mask trims corners.
                  var css = 'iframe{background:transparent!important;'
                    + '-webkit-mask-image:radial-gradient(ellipse 54% 48% '
                    + 'at 50% 46%,black 62%,transparent 78%);'
                    + 'mask-image:radial-gradient(ellipse 54% 48% '
                    + 'at 50% 46%,black 62%,transparent 78%);}'
                    + (dark
                      ? 'iframe{mix-blend-mode:screen;filter:none;transform:scale(.84);transform-origin:50% 0;}'
                      : 'iframe{mix-blend-mode:multiply;'
                        + 'filter:invert(0.88);opacity:.92;}');
                  if (style.textContent !== css) {
                    style.textContent = css;
                  }
                }
              } catch (e) {
                window.__cgptAppearanceError =
                  String(e && e.message ? e.message : e);
              }
            }
            window.__cgptApplyAppearance = apply;
            apply();
            // Watchdog around the locked Dot script: after the
            // activity panel closes, ChatGPT can swap the pill for a
            // wide status container and leave the avatar at the edge.
            // Re-centre the orbit avatar and cap the wide pill.
            if (!window.__cgptDotWatchdog &&
                location.pathname.indexOf('/dots/') !== -1) {
              window.__cgptDotWatchdog = true;
              setInterval(function () {
                try {
                  var frames = document.querySelectorAll('iframe');
                  Array.prototype.forEach.call(frames, function (f) {
                    if ((f.src || '').indexOf('orbit-renderer') === -1) {
                      return;
                    }
                    var r = f.getBoundingClientRect();
                    var cx = r.left + r.width / 2;
                    if (Math.abs(cx - window.innerWidth / 2) > 12 &&
                        r.width > 30) {
                      f.style.setProperty('position', 'fixed',
                        'important');
                      f.style.setProperty('left',
                        'calc(50% - ' + (r.width / 2) + 'px)',
                        'important');
                      f.style.setProperty('top', '0', 'important');
                      f.style.setProperty('z-index', '9999',
                        'important');
                    }
                  });
                  var panels = document.querySelectorAll(
                    '[role="dialog"],aside,div');
                  Array.prototype.forEach.call(panels, function (el) {
                    var r = el.getBoundingClientRect();
                    var t = el.textContent || '';
                    if (r.width > window.innerWidth && r.height > 300 &&
                        t.indexOf('Hoạt động') !== -1 &&
                        t.indexOf('Tệp') !== -1) {
                      el.style.setProperty('width', '100vw',
                        'important');
                      el.style.setProperty('max-width', '100vw',
                        'important');
                      el.style.setProperty('left', '0', 'important');
                      el.style.setProperty('right', '0', 'important');
                      el.style.setProperty('transform', 'none',
                        'important');
                    }
                  });
                  var divs = document.querySelectorAll('div');
                  Array.prototype.forEach.call(divs, function (d) {
                    var r = d.getBoundingClientRect();
                    if (r.width > 180 && r.top > 40 && r.top < 140 &&
                        (d.textContent || '').indexOf('Dot') !== -1 &&
                        d.style.position === 'fixed') {
                      d.style.setProperty('max-width', '150px',
                        'important');
                      d.style.setProperty('overflow', 'hidden',
                        'important');
                      d.style.setProperty('left',
                        'calc(50% - 75px)', 'important');
                      d.style.setProperty('top', '54px', 'important');
                    }
                  });
                } catch (e) {}
              }, 1000);
            }
            if (!window.__cgptAppearanceWatching && document.body) {
              window.__cgptAppearanceWatching = true;
              var timer = null;
              new MutationObserver(function () {
                if (timer) { return; }
                timer = setTimeout(function () {
                  timer = null;
                  apply();
                }, 400);
              }).observe(document.documentElement,
                { attributes: true, attributeFilter: ['class'] });
            }
            return 'ok:' + APPEARANCE;
          } catch (e) {
            return 'ERR:' + String(e && e.message ? e.message : e);
          }
        })();
        """
    }

    private func documentStartScript() -> String {
        return """
        (function () {
          var MODE = '\(displayMode.rawValue)';
          var APPEARANCE = '\(appearanceMode.rawValue)';
          window.__chatGPTWebV15DisplayMode = MODE;
          try {
            localStorage.setItem('sidebar-expanded-state', 'false');
            // Enforce the chosen appearance before ChatGPT's own scripts
            // read it. Without this the page follows the phone's system
            // scheme and stays dark while Settings shows light.
            if (APPEARANCE === 'dark' || APPEARANCE === 'light') {
              localStorage.setItem('theme', APPEARANCE);
            } else {
              localStorage.removeItem('theme');
            }
          } catch (e) {}

          // Desktop identity for feature gating, without touching touch
          // support: maxTouchPoints stays real so taps, the composer and
          // voice input keep working on the phone.
          if (MODE === 'pc') {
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
          }

          // Report a mouse-like pointer so desktop controls gated on
          // hover / fine pointer are offered. Width queries are left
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
              var forced = null;
              if (APPEARANCE === 'dark' || APPEARANCE === 'light') {
                if (normalized === '(prefers-color-scheme:dark)') {
                  forced = APPEARANCE === 'dark';
                } else if (normalized === '(prefers-color-scheme:light)') {
                  forced = APPEARANCE === 'light';
                }
              }
              if (forced === null && MODE === 'pc' &&
                  Object.prototype.hasOwnProperty.call(desktopQueries, normalized)) {
                forced = desktopQueries[normalized];
              }
              if (forced !== null) {
                return {
                  matches: forced,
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
         try {
          if (window.__cgptInstalled) {
            if (window.__cgptApplySettings) {
              window.__cgptApplySettings(\(pageSettingsJSON()));
            }
            return;
          }
          window.__cgptInstalled = true;
          var settings = \(pageSettingsJSON());
          var extraShown = 0;
          var applying = false;
          var cachedDotPill = null;
          var cachedDotAvatar = null;
          var cachedScrollContainer = null;
          var lastDotSearch = 0;
          window.__cgptError = '';
          function post(payload) {
            try {
              if (window.webkit && window.webkit.messageHandlers &&
                  window.webkit.messageHandlers.chatGPTWebV15) {
                window.webkit.messageHandlers.chatGPTWebV15.postMessage(payload);
              }
            } catch (e) {}
          }

          function fixViewport() {
            if (!document.head) { return; }
            var meta = document.querySelector('meta[name="viewport"]');
            if (!meta) {
              meta = document.createElement('meta');
              meta.name = 'viewport';
              document.head.appendChild(meta);
            }
            var content = 'width=device-width, initial-scale=1.0, viewport-fit=cover';
            if (meta.content !== content) { meta.content = content; }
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
            // Deliberately narrow rules. An earlier broad
            // [class*="max-w-"] override broke centred desktop headers
            // (the Dot avatar drifted to the left edge), so width caps
            // are left to ChatGPT itself.
            var css = ''
              + 'html,body{width:100%!important;max-width:100vw!important;overflow-x:hidden!important;}'
              + 'main{min-width:0!important;}'
              + '[role="dialog"]{max-width:calc(100vw - 16px)!important;}'
              + 'pre,table{display:block;max-width:100%;overflow-x:auto;}'
              + 'img,video{max-width:100%;}'
              + '#cgpt-show-older{display:block;margin:16px auto;padding:9px 18px;'
              + 'border-radius:999px;border:1px solid rgba(128,128,128,.45);'
              + 'background:rgba(128,128,128,.14);color:inherit;'
              + 'font:500 14px -apple-system,system-ui,sans-serif;'
              + '-webkit-appearance:none;appearance:none;}';
            if (settings.light) {
              // Backdrop blur is the most expensive paint effect on a
              // 4 GB phone; flatten it and let off-screen turns skip
              // rendering entirely.
              css += ''
                + '[class*="backdrop-blur"],[style*="backdrop-filter"]{'
                + 'backdrop-filter:none!important;-webkit-backdrop-filter:none!important;}'
                + 'article,[data-testid^="conversation-turn"]{'
                + 'content-visibility:auto;contain-intrinsic-size:auto 240px;}'
                + 'pre,table{content-visibility:auto;contain-intrinsic-size:auto 160px;}';
            }
            if (style.textContent !== css) { style.textContent = css; }
            var fontSize = (16 * (settings.fontScale || 1)).toFixed(1) + 'px';
            if (document.documentElement.style.fontSize !== fontSize) {
              document.documentElement.style.fontSize = fontSize;
            }
          }

          function isDark() {
            if (settings.appearance === 'dark') { return true; }
            if (settings.appearance === 'light') { return false; }
            try {
              return window.matchMedia('(prefers-color-scheme: dark)').matches;
            } catch (e) { return false; }
          }

          function applyAppearance() {
            var dark = isDark();
            document.documentElement.classList.toggle('dark', dark);
            document.documentElement.classList.toggle('light', !dark);
            document.documentElement.dataset.theme = dark ? 'dark' : 'light';
            if (document.body) {
              document.body.classList.toggle('dark', dark);
              document.body.classList.toggle('light', !dark);
            }
            document.documentElement.style.colorScheme = dark ? 'dark' : 'light';
            try {
              if (settings.appearance === 'system') {
                localStorage.removeItem('theme');
              } else {
                localStorage.setItem('theme', dark ? 'dark' : 'light');
              }
            } catch (e) {}
          }

          // --- Dot header centring -------------------------------------
          // In PC mode the Dot header is laid out for a wide desktop
          // column, so on a phone the avatar and the "Dot" pill sit left
          // of centre. A one-shot transform delta proved unreliable on
          // device: the visible pill is a wide container around the Dot
          // button, and React re-renders can drop inline transforms.
          // Instead, pin the pill container and the avatar to the exact
          // horizontal centre with fixed positioning, then verify the
          // measured centre and correct any remaining offset. The chat
          // column itself is untouched.
          function dotContainer(el, maxWidth, maxHeight, maxControls) {
            var best = el;
            var parent = el.parentElement;
            var depth = 0;
            while (parent && depth < 5) {
              var rect = parent.getBoundingClientRect();
              var text = (parent.textContent || '').trim();
              if (rect.width > maxWidth || rect.height > maxHeight ||
                  rect.top < -10 || text.length > 220) { break; }
              // Stop before an ancestor that also holds other header
              // controls (call, customise, more): centring that box
              // would drag those buttons into the middle too.
              var controls = parent.querySelectorAll(
                'button, a, [role="button"], svg, img').length;
              if (controls > maxControls) { break; }
              if (rect.width >= best.getBoundingClientRect().width) {
                best = parent;
              }
              parent = parent.parentElement;
              depth += 1;
            }
            return best;
          }

          function findDotPill() {
            if (cachedDotPill && cachedDotPill.isConnected) { return cachedDotPill; }
            cachedDotPill = null;
            cachedDotAvatar = null;
            var now = Date.now();
            if (now - lastDotSearch < 500) { return null; }
            lastDotSearch = now;
            // The Dot label may be a plain leaf span/div inside a wider
            // button that also carries the conversation title, so search
            // leaf elements too, not only buttons.
            var candidates = document.querySelectorAll(
              'button, a, [role="button"], div, span');
            var best = null;
            var bestArea = Infinity;
            Array.prototype.forEach.call(candidates, function (el) {
              if (el.childElementCount > 0 &&
                  el.tagName !== 'BUTTON' && el.tagName !== 'A') { return; }
              var text = (el.textContent || '').trim();
              if (!/^Dot\\s*[\\u203a>]?$/.test(text)) { return; }
              var rect = el.getBoundingClientRect();
              if (rect.top > 240 || rect.width < 24 || rect.width > 220 ||
                  rect.height < 16 || rect.height > 80) { return; }
              var area = rect.width * rect.height;
              if (area < bestArea) { bestArea = area; best = el; }
            });
            if (best) {
              best = dotContainer(best, window.innerWidth * 0.82, 130, 2);
            }
            cachedDotPill = best;
            return best;
          }

          function findDotAvatar(pill) {
            if (cachedDotAvatar && cachedDotAvatar.isConnected) {
              return cachedDotAvatar;
            }
            cachedDotAvatar = null;
            var pillRect = pill.getBoundingClientRect();
            var pillCenterX = pillRect.left + pillRect.width / 2;
            var candidates = document.querySelectorAll(
              'img, svg, canvas, video, [class*="avatar" i], [aria-label*="Dot" i]');
            var best = null;
            var bestScore = Infinity;
            Array.prototype.forEach.call(candidates, function (el) {
              if (pill.contains(el)) { return; }
              var rect = el.getBoundingClientRect();
              // Header action icons (call/customise/more) are ~24px
              // svgs sitting near the centre; scoring by distance alone
              // picked one of them as the "avatar" and pinned it to the
              // middle. The real Dot avatar is a large cloud, so require
              // a big element and never an icon inside a labelled button.
              if (rect.width < 40 || rect.width > 170 ||
                  rect.height < 40 || rect.height > 170) { return; }
              var hostButton = el.closest ? el.closest('button, a') : null;
              if (hostButton &&
                  (hostButton.getAttribute('aria-label') || '').length > 0) {
                return;
              }
              if (rect.top > 240 || rect.bottom < pillRect.top - 140) { return; }
              var centerX = rect.left + rect.width / 2;
              if (Math.abs(centerX - pillCenterX) > 300) { return; }
              var score = Math.abs(centerX - pillCenterX) * 2 +
                Math.abs(pillRect.top - rect.bottom) - rect.width;
              if (score < bestScore) { bestScore = score; best = el; }
            });
            if (best) {
              best = dotContainer(best, 190, 190, 1);
            }
            cachedDotAvatar = best;
            return best;
          }

          function centerElement(el) {
            if (!el) { return; }
            var rect = el.getBoundingClientRect();
            var centerX = rect.left + rect.width / 2;
            var offset = window.innerWidth / 2 - centerX;
            if (el.dataset.cgptCentered === '1' && Math.abs(offset) < 6) {
              return;
            }
            if (el.dataset.cgptCentered !== '1') {
              el.dataset.cgptTop = String(Math.max(0, rect.top));
              el.dataset.cgptCorrection = '0';
            }
            var correction = parseFloat(el.dataset.cgptCorrection || '0');
            var halfWidth = rect.width / 2;
            el.style.setProperty('position', 'fixed', 'important');
            el.style.setProperty('left',
              'calc(50% - ' + halfWidth.toFixed(1) + 'px + ' +
              correction.toFixed(1) + 'px)', 'important');
            el.style.setProperty('top', el.dataset.cgptTop + 'px', 'important');
            el.style.setProperty('margin-left', '0', 'important');
            el.style.setProperty('margin-right', '0', 'important');
            el.style.setProperty('transform', 'none', 'important');
            el.style.setProperty('z-index', '9999', 'important');
            el.dataset.cgptCentered = '1';
            // Verify on the next frame: a transformed ancestor makes
            // fixed positioning relative to that ancestor, so measure
            // the real centre and fold any residual offset in.
            var verify = function () {
              if (!el.isConnected) { return; }
              var nowRect = el.getBoundingClientRect();
              var residual = window.innerWidth / 2 -
                (nowRect.left + nowRect.width / 2);
              if (Math.abs(residual) >= 3) {
                var next = parseFloat(el.dataset.cgptCorrection || '0') +
                  residual;
                el.dataset.cgptCorrection = String(next);
                el.style.setProperty('left',
                  'calc(50% - ' + (nowRect.width / 2).toFixed(1) +
                  'px + ' + next.toFixed(1) + 'px)', 'important');
              }
            };
            if (window.requestAnimationFrame) {
              window.requestAnimationFrame(verify);
            } else {
              setTimeout(verify, 16);
            }
          }

          function uncenterElement(el) {
            if (!el || el.dataset.cgptCentered !== '1') { return; }
            ['position', 'left', 'top', 'margin-left', 'margin-right',
             'transform', 'z-index'].forEach(function (prop) {
              el.style.removeProperty(prop);
            });
            delete el.dataset.cgptCentered;
            delete el.dataset.cgptTop;
            delete el.dataset.cgptCorrection;
          }

          function overlayPanelOpen() {
            var panels = document.querySelectorAll(
              '[role="dialog"], aside, [class*="panel" i], [class*="drawer" i]');
            var open = false;
            Array.prototype.forEach.call(panels, function (el) {
              if (open) { return; }
              var rect = el.getBoundingClientRect();
              if (rect.width < 200 || rect.height < 200) { return; }
              var text = el.textContent || '';
              if (text.indexOf('Hoạt động') !== -1 &&
                  (text.indexOf('Tùy chỉnh') !== -1 ||
                   text.indexOf('Tệp') !== -1)) {
                open = true;
              }
            });
            return open;
          }

          function centerDot() {
            // While the activity/files panel is open, Dot must return
            // to its natural place behind the panel instead of floating
            // centred on top of it.
            if (overlayPanelOpen()) {
              uncenterElement(cachedDotPill);
              uncenterElement(cachedDotAvatar);
              return;
            }
            var pill = findDotPill();
            if (!pill) { return; }
            centerElement(pill);
            centerElement(findDotAvatar(pill));
          }

          // --- Light mode: collapse older turns ------------------------
          function findTurns() {
            var turns = Array.prototype.slice.call(
              document.querySelectorAll('[data-testid^="conversation-turn"]'));
            if (turns.length < 2) {
              turns = Array.prototype.slice.call(
                document.querySelectorAll('main article'));
            }
            var turnSet = new Set(turns);
            return turns.filter(function (el) {
              var parent = el.parentElement;
              while (parent) {
                if (turnSet.has(parent)) { return false; }
                parent = parent.parentElement;
              }
              return true;
            });
          }

          function scrollContainer() {
            if (cachedScrollContainer && cachedScrollContainer.isConnected &&
                cachedScrollContainer.scrollHeight >
                  cachedScrollContainer.clientHeight) {
              return cachedScrollContainer;
            }
            var candidates = document.querySelectorAll('main, main div');
            var best = null;
            var bestRoom = 0;
            Array.prototype.forEach.call(candidates, function (el) {
              var room = el.scrollHeight - el.clientHeight;
              if (room > bestRoom && el.clientHeight > 200) {
                var overflow = window.getComputedStyle(el).overflowY;
                if (overflow === 'auto' || overflow === 'scroll') {
                  best = el;
                  bestRoom = room;
                }
              }
            });
            cachedScrollContainer = best;
            return best;
          }

          function applyLightMode() {
            var turns = findTurns();
            var button = document.getElementById('cgpt-show-older');
            if (!settings.light) {
              turns.forEach(function (el) {
                if (el.dataset.cgptHidden === '1') {
                  el.style.display = '';
                  delete el.dataset.cgptHidden;
                }
              });
              if (button && button.parentNode) {
                button.parentNode.removeChild(button);
              }
              return;
            }
            var images = document.querySelectorAll('main img:not([data-cgpt-lazy])');
            Array.prototype.forEach.call(images, function (img) {
              img.dataset.cgptLazy = '1';
              if (!img.complete) { img.loading = 'lazy'; }
              img.decoding = 'async';
            });
            var keep = (settings.visibleTurns || 20) + extraShown;
            var hiddenCount = Math.max(0, turns.length - keep);
            turns.forEach(function (el, index) {
              var shouldHide = index < hiddenCount;
              if (shouldHide && el.dataset.cgptHidden !== '1') {
                el.style.display = 'none';
                el.dataset.cgptHidden = '1';
              } else if (!shouldHide && el.dataset.cgptHidden === '1') {
                el.style.display = '';
                delete el.dataset.cgptHidden;
              }
            });
            if (hiddenCount > 0 && turns[hiddenCount] &&
                turns[hiddenCount].parentNode) {
              var label = 'Hiện thêm tin cũ (' + hiddenCount + ' lượt đang gập)';
              if (button && button.parentNode === turns[hiddenCount].parentNode &&
                  button.nextSibling === turns[hiddenCount]) {
                button.dataset.hiddenCount = String(hiddenCount);
                if (button.textContent !== label) { button.textContent = label; }
              } else {
                if (button && button.parentNode) {
                  button.parentNode.removeChild(button);
                }
                button = document.createElement('button');
                button.id = 'cgpt-show-older';
                button.type = 'button';
                button.textContent = label;
                button.dataset.hiddenCount = String(hiddenCount);
                button.addEventListener('click', function () {
                  var beforeTop = button.getBoundingClientRect().top;
                  var wasHidden = parseInt(button.dataset.hiddenCount, 10) || 0;
                  extraShown += 10;
                  applyLightMode();
                  var firstVisible = findTurns()[Math.max(0, wasHidden - 10)];
                  if (firstVisible) {
                    var delta = firstVisible.getBoundingClientRect().top - beforeTop;
                    var container = scrollContainer();
                    if (container) { container.scrollTop += delta; }
                    else { window.scrollBy(0, delta); }
                  }
                });
                turns[hiddenCount].parentNode.insertBefore(
                  button, turns[hiddenCount]);
              }
            } else if (button && button.parentNode) {
              button.parentNode.removeChild(button);
            }
          }

          function bindVoiceButton() {
            try {
              var voiceBtn = document.querySelector('[aria-label="Hold to speak"]');
              var micBtn = document.querySelector('[aria-label="Start voice input"]');
              if (voiceBtn && micBtn && !voiceBtn.dataset.cgptVoiceBound) {
                voiceBtn.dataset.cgptVoiceBound = '1';
                voiceBtn.addEventListener('mousedown', function () { micBtn.click(); });
                voiceBtn.addEventListener('touchstart', function () { micBtn.click(); },
                  { passive: true });
              }
            } catch (e) {}
          }

          function applyAll() {
            if (applying || !document.body) { return; }
            applying = true;
            try {
              applyAppearance();
              applyLayout();
              // Dot centring is owned by the locked standalone
              // dotScript; the large script must not fight it.
              applyLightMode();
              bindVoiceButton();
            } catch (e) {
              window.__cgptError = String(e && e.message ? e.message : e);
            } finally {
              applying = false;
            }
          }

          window.__cgptApplySettings = function (next) {
            if (next) {
              var keepChanged = next.visibleTurns !== settings.visibleTurns ||
                next.light !== settings.light;
              settings = next;
              if (keepChanged) { extraShown = 0; }
            }
            applyAll();
          };

          function composerElement() {
            return document.querySelector('textarea') ||
              document.querySelector('[contenteditable="true"]');
          }

          function composerText() {
            var composer = composerElement();
            if (!composer) { return ''; }
            return composer.tagName === 'TEXTAREA'
              ? composer.value : (composer.innerText || '');
          }

          window.__cgptSnapshotState = function () {
            var container = scrollContainer();
            return {
              url: location.href,
              draft: composerText(),
              scrollY: container ? container.scrollTop : window.scrollY
            };
          };

          window.__cgptRestoreState = function (draft, scrollY) {
            if (draft) {
              var composer = composerElement();
              if (composer && !composerText().trim()) {
                if (composer.tagName === 'TEXTAREA') {
                  var setter = Object.getOwnPropertyDescriptor(
                    window.HTMLTextAreaElement.prototype, 'value').set;
                  setter.call(composer, draft);
                } else {
                  composer.textContent = draft;
                }
                composer.dispatchEvent(new Event('input', { bubbles: true }));
              }
            }
            if (scrollY) {
              var container = scrollContainer();
              if (container) { container.scrollTop = scrollY; }
              else { window.scrollTo(0, scrollY); }
            }
            return true;
          };

          // Bottom pin: stay locked to the latest message while
          // Dot replies and after any reload/re-entry, unless the
          // user deliberately scrolls up to read history.
          var pinnedBottom = true;
          try {
            pinnedBottom = localStorage.getItem('cgptPinnedBottom') !== '0';
          } catch (e) {}
          function atBottom() {
            var c = scrollContainer();
            if (!c) { return true; }
            return c.scrollHeight - c.scrollTop - c.clientHeight < 160;
          }
          function goBottom() {
            var c = scrollContainer();
            if (c) { c.scrollTop = c.scrollHeight; }
            else { window.scrollTo(0, document.body.scrollHeight); }
          }
          var userScrolling = false;
          document.addEventListener('touchmove', function () {
            userScrolling = true;
          }, { passive: true, capture: true });
          document.addEventListener('scroll', function () {
            if (userScrolling) {
              pinnedBottom = atBottom();
              try {
                localStorage.setItem('cgptPinnedBottom',
                  pinnedBottom ? '1' : '0');
              } catch (e) {}
              userScrolling = false;
            }
          }, { passive: true, capture: true });
          if (document.body) {
            var pinObserver = new MutationObserver(function () {
              if (pinnedBottom) { goBottom(); }
            });
            pinObserver.observe(document.body,
              { childList: true, subtree: true, characterData: true });
          }
          // After load/reload, keep returning to bottom for a few
          // seconds while history streams in.
          if (pinnedBottom) {
            var pinTicks = 0;
            var pinTimer = setInterval(function () {
              goBottom();
              pinTicks += 1;
              if (pinTicks > 12) { clearInterval(pinTimer); }
            }, 400);
          }

          var draftTimer = null;
          document.addEventListener('input', function (event) {
            var target = event.target;
            if (!target) { return; }
            var isComposer = target.tagName === 'TEXTAREA' ||
              target.getAttribute('contenteditable') === 'true';
            if (!isComposer) { return; }
            if (draftTimer) { clearTimeout(draftTimer); }
            draftTimer = setTimeout(function () {
              post({ type: 'draft', text: composerText(), url: location.href });
            }, 500);
          }, true);

          var scrollTimer = null;
          document.addEventListener('scroll', function () {
            if (scrollTimer) { return; }
            scrollTimer = setTimeout(function () {
              scrollTimer = null;
              var container = scrollContainer();
              post({
                type: 'scroll',
                y: container ? container.scrollTop : window.scrollY,
                url: location.href
              });
            }, 1000);
          }, { passive: true, capture: true });

          var applyTimer = null;
          function scheduleApply() {
            if (applyTimer) { return; }
            applyTimer = setTimeout(function () {
              applyTimer = null;
              applyAll();
            }, 350);
          }

          window.addEventListener('resize', scheduleApply);
          if (document.body) {
            var observer = new MutationObserver(function () {
              if (!applying) { scheduleApply(); }
            });
            observer.observe(document.body, { childList: true, subtree: true });
          }
          applyAll();
         } catch (e) {
          window.__cgptError = String(e && e.message ? e.message : e);
         }
         return window.__cgptError || 'ok';
        })();
        """
    }

    // MARK: - Session cookie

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
        let account = currentAccount
        let key = account.isDefault
            ? DefaultsKey.sessionCookie
            : DefaultsKey.sessionCookie + "." + account.id
        UserDefaults.standard.set(trimmed, forKey: key)
        injectSessionCookie { [weak self] in
            self?.loadChatGPT()
        }
    }

    private func clearSessionCookie() {
        let account = currentAccount
        let key = account.isDefault
            ? DefaultsKey.sessionCookie
            : DefaultsKey.sessionCookie + "." + account.id
        UserDefaults.standard.removeObject(forKey: key)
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

    // MARK: - Loading

    private func loadInitialPage() {
        let defaults = UserDefaults.standard
        if let last = defaults.string(forKey: lastURLKey)
            ?? (currentAccount.isDefault
                ? defaults.string(forKey: DefaultsKey.lastURL) : nil),
           let url = URL(string: last),
           isChatGPTRelatedHost(url.host) {
            webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad))
            return
        }
        loadChatGPT()
    }

    private func loadChatGPT() {
        guard let url = URL(string: "https://chatgpt.com/") else { return }
        webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad))
    }

    /// A new account starts on ChatGPT's own login page inside its
    /// isolated profile, like signing in on a separate browser.
    private func loadLoginPage() {
        guard let url = URL(string: "https://chatgpt.com/auth/login") else { return }
        webView.load(URLRequest(url: url))
    }

    private func restoreSavedStateIfNeeded() {
        guard !didRestoreSavedState, let currentURL = webView.url?.absoluteString else {
            return
        }
        didRestoreSavedState = true
        let defaults = UserDefaults.standard
        var draft = ""
        var scrollY = 0.0
        let draftPage = defaults.string(forKey: draftURLKey)
            ?? (currentAccount.isDefault
                ? defaults.string(forKey: DefaultsKey.draftURL) : nil)
        if draftPage == currentURL {
            draft = defaults.string(forKey: draftTextKey)
                ?? (currentAccount.isDefault
                    ? defaults.string(forKey: DefaultsKey.draftText) ?? "" : "")
        }
        let scrollPage = defaults.string(forKey: scrollURLKey)
            ?? (currentAccount.isDefault
                ? defaults.string(forKey: DefaultsKey.scrollURL) : nil)
        if scrollPage == currentURL {
            scrollY = defaults.object(forKey: scrollYKey) != nil
                ? defaults.double(forKey: scrollYKey)
                : (currentAccount.isDefault
                    ? defaults.double(forKey: DefaultsKey.scrollY) : 0)
        }
        guard !draft.isEmpty || scrollY > 0 else { return }
        let draftJSON = (try? JSONSerialization.data(withJSONObject: [draft]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        // draftJSON is a one-element array; unwrap it in JS.
        webView.evaluateJavaScript(
            "window.__cgptRestoreState && window.__cgptRestoreState(\(draftJSON)[0], \(scrollY));",
            completionHandler: nil
        )
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else { return }
        let defaults = UserDefaults.standard
        switch type {
        case "draft":
            defaults.set(dict["text"] as? String ?? "", forKey: draftTextKey)
            defaults.set(dict["url"] as? String, forKey: draftURLKey)
        case "scroll":
            if let y = dict["y"] as? Double {
                defaults.set(y, forKey: scrollYKey)
            }
            defaults.set(dict["url"] as? String, forKey: scrollURLKey)
            if let url = dict["url"] as? String {
                defaults.set(url, forKey: lastURLKey)
                defaults.set(url, forKey: DefaultsKey.lastURL)
            }
        default:
            break
        }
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
        if let url = webView.url?.absoluteString {
            UserDefaults.standard.set(url, forKey: lastURLKey)
            UserDefaults.standard.set(url, forKey: DefaultsKey.lastURL)
        }
        // Safety net: if the user script did not run in this document
        // (observed on device as dark chat + no-diagnostic), inject it
        // directly. The script is idempotent via __cgptInstalled.
        webView.evaluateJavaScript(documentEndScript(), completionHandler: nil)
        webView.evaluateJavaScript(dotScript(), completionHandler: nil)
        webView.evaluateJavaScript(appearanceScript(),
                                   completionHandler: nil)
        restoreSavedStateIfNeeded()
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
        // iOS killed the web process under memory pressure. Reload the
        // saved conversation and restore draft/scroll instead of dropping
        // the user on the home page.
        didRestoreSavedState = false
        loadInitialPage()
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

/// WKUserContentController retains its message handlers; this wrapper keeps
/// the view controller from being retained by its own web view.
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
