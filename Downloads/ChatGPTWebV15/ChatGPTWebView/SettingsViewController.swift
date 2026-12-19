import UIKit

struct SettingsState {
    var displayMode: DisplayMode
    var appearanceMode: AppearanceMode
    var chatTheme: ChatTheme
    var lightModeEnabled: Bool
    var visibleTurns: Int
    var keepConnectionEnabled: Bool
    var fontScale: Double
    var accounts: [AccountProfile]
    var currentAccountID: String
    var hasSessionCookie: Bool
    var multiAccountPersistent: Bool
}

struct SettingsCallbacks {
    var onDisplayModeChanged: (DisplayMode) -> Void
    var onAppearanceChanged: (AppearanceMode) -> Void
    var onChatThemeChanged: (ChatTheme) -> Void
    var onLightModeChanged: (Bool, Int) -> Void
    var onKeepConnectionChanged: (Bool) -> Void
    var onFontScaleChanged: (Double) -> Void
    var onSwitchAccount: (String) -> Void
    var onAddAccount: (String) -> Void
    var onDeleteAccount: (String) -> Void
    var onRequestCacheSize: (@escaping (String) -> Void) -> Void
    var onClearCache: (@escaping (String) -> Void) -> Void
    var onSaveSessionCookie: (String) -> Void
    var onClearSessionCookie: () -> Void
    var onReload: () -> Void
    var onHome: () -> Void
}

/// Settings sheet reached from the floating gear button. Native UI, so it
/// stays inside the safe area and remains tappable while the page loads.
final class SettingsViewController: UIViewController {

    private var state: SettingsState
    private let callbacks: SettingsCallbacks

    private let modeControl = UISegmentedControl(items: DisplayMode.allCases.map { $0.title })
    private let modeDetailLabel = UILabel()
    private let accountStack = UIStackView()
    private let appearanceControl = UISegmentedControl(
        items: AppearanceMode.allCases.map { $0.title })
    private let themeStack = UIStackView()
    private let fontSlider = UISlider()
    private let fontValueLabel = UILabel()
    private let lightSwitch = UISwitch()
    private let turnsControl = UISegmentedControl(items: ["12", "20", "40"])
    private let keepConnectionSwitch = UISwitch()
    private let cacheSizeLabel = UILabel()
    private let tokenField = UITextField()
    private let tokenStatusLabel = UILabel()

    private let turnOptions = [12, 20, 40]

    init(state: SettingsState, callbacks: SettingsCallbacks) {
        self.state = state
        self.callbacks = callbacks
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Cài đặt"
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Xong",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )
        setUpLayout()
        refreshCacheSize()
    }

    // MARK: - Layout

    private func setUpLayout() {
        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safeArea.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -20),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -20)
        ])

        // Display mode
        stack.addArrangedSubview(sectionLabel("Chế độ hiển thị"))
        modeControl.selectedSegmentIndex =
            DisplayMode.allCases.firstIndex(of: state.displayMode) ?? 0
        modeDetailLabel.text = state.displayMode.detail
        styleSegmented(modeControl)
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        stack.addArrangedSubview(modeControl)
        modeDetailLabel.font = .preferredFont(forTextStyle: .footnote)
        modeDetailLabel.textColor = .secondaryLabel
        modeDetailLabel.numberOfLines = 0
        stack.addArrangedSubview(modeDetailLabel)

        // Accounts
        stack.addArrangedSubview(sectionLabel("Tài khoản"))
        stack.addArrangedSubview(noteLabel(
            state.multiAccountPersistent
                ? "Mỗi tài khoản là một trình duyệt riêng: chuyển tài khoản không làm tài khoản cũ bị đăng xuất."
                : "Mỗi tài khoản là một trình duyệt riêng. Trên iOS dưới 17, tài khoản phụ có thể phải đăng nhập lại sau khi app bị đóng hẳn."
        ))
        accountStack.axis = .vertical
        accountStack.spacing = 8
        stack.addArrangedSubview(accountStack)
        rebuildAccountRows()
        stack.addArrangedSubview(
            actionButton(title: "Thêm tài khoản", filled: false, action: #selector(addAccountTapped))
        )

        // Appearance
        stack.addArrangedSubview(sectionLabel("Giao diện"))
        appearanceControl.selectedSegmentIndex =
            AppearanceMode.allCases.firstIndex(of: state.appearanceMode) ?? 0
        styleSegmented(appearanceControl)
        appearanceControl.addTarget(
            self, action: #selector(appearanceChanged), for: .valueChanged)
        stack.addArrangedSubview(appearanceControl)

        stack.addArrangedSubview(sectionLabel("Nền khung chat"))
        themeStack.axis = .vertical
        themeStack.spacing = 8
        stack.addArrangedSubview(themeStack)
        rebuildThemeRows()

        let fontRow = UIStackView()
        fontRow.axis = .horizontal
        fontRow.spacing = 12
        fontRow.alignment = .center
        let fontLabel = UILabel()
        fontLabel.text = "Cỡ chữ"
        fontLabel.font = .preferredFont(forTextStyle: .body)
        fontSlider.minimumValue = 0.9
        fontSlider.maximumValue = 1.2
        fontSlider.value = Float(state.fontScale)
        fontSlider.addTarget(self, action: #selector(fontChanged), for: .valueChanged)
        fontValueLabel.font = .preferredFont(forTextStyle: .footnote)
        fontValueLabel.textColor = .secondaryLabel
        updateFontLabel()
        fontRow.addArrangedSubview(fontLabel)
        fontRow.addArrangedSubview(fontSlider)
        fontRow.addArrangedSubview(fontValueLabel)
        stack.addArrangedSubview(fontRow)

        // Performance
        stack.addArrangedSubview(sectionLabel("Hiệu năng"))
        lightSwitch.isOn = state.lightModeEnabled
        lightSwitch.addTarget(self, action: #selector(lightChanged), for: .valueChanged)
        stack.addArrangedSubview(switchRow(
            title: "Chế độ nhẹ cho chat dài",
            subtitle: "Gập tin cũ, giảm hiệu ứng mờ, tải ảnh chậm để đỡ treo và reload",
            toggle: lightSwitch
        ))
        let turnsLabel = UILabel()
        turnsLabel.text = "Số lượt tin hiện sẵn"
        turnsLabel.font = .preferredFont(forTextStyle: .body)
        stack.addArrangedSubview(turnsLabel)
        turnsControl.selectedSegmentIndex =
            turnOptions.firstIndex(of: state.visibleTurns) ?? 1
        styleSegmented(turnsControl)
        turnsControl.addTarget(self, action: #selector(lightChanged), for: .valueChanged)
        stack.addArrangedSubview(turnsControl)

        keepConnectionSwitch.isOn = state.keepConnectionEnabled
        keepConnectionSwitch.addTarget(
            self, action: #selector(keepConnectionChanged), for: .valueChanged)
        stack.addArrangedSubview(switchRow(
            title: "Giữ kết nối khi chuyển app",
            subtitle: "Lưu vị trí, nháp và xin iOS thêm thời gian ngắn để trả lời đang chạy kịp xong. iOS vẫn có thể đóng app nền khi thiếu RAM; quay lại sẽ khôi phục đúng cuộc chat.",
            toggle: keepConnectionSwitch
        ))

        // Cache
        stack.addArrangedSubview(sectionLabel("Bộ nhớ đệm"))
        cacheSizeLabel.font = .preferredFont(forTextStyle: .body)
        cacheSizeLabel.text = "Đang tính dung lượng…"
        stack.addArrangedSubview(cacheSizeLabel)
        stack.addArrangedSubview(noteLabel(
            "Xoá cache chỉ xoá file tạm, không xoá đăng nhập của bất kỳ tài khoản nào."
        ))
        stack.addArrangedSubview(
            actionButton(title: "Xoá cache cho nhẹ app", filled: false, action: #selector(clearCacheTapped))
        )

        // Token
        stack.addArrangedSubview(sectionLabel("Đăng nhập bằng session token"))
        tokenStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        tokenStatusLabel.textColor = .secondaryLabel
        tokenStatusLabel.numberOfLines = 0
        tokenStatusLabel.text = state.hasSessionCookie
            ? "Tài khoản đang dùng đã có token được lưu. Dán token mới nếu muốn thay."
            : "Tài khoản đang dùng chưa có token. Anh có thể đăng nhập trực tiếp trên trang, hoặc dán session token nếu trang đăng nhập bị lỗi."
        stack.addArrangedSubview(tokenStatusLabel)

        tokenField.placeholder = "Dán __Secure-next-auth.session-token"
        tokenField.isSecureTextEntry = true
        tokenField.autocapitalizationType = .none
        tokenField.autocorrectionType = .no
        tokenField.keyboardType = .asciiCapable
        tokenField.returnKeyType = .done
        tokenField.borderStyle = .roundedRect
        tokenField.backgroundColor = .secondarySystemBackground
        tokenField.heightAnchor.constraint(equalToConstant: 48).isActive = true
        tokenField.addTarget(self, action: #selector(saveTokenTapped), for: .editingDidEndOnExit)
        stack.addArrangedSubview(tokenField)
        stack.addArrangedSubview(noteLabel("Token chỉ lưu trên máy này. Không gửi token cho người khác."))
        stack.addArrangedSubview(
            actionButton(title: "Lưu token và tải lại", filled: true, action: #selector(saveTokenTapped))
        )
        stack.addArrangedSubview(
            actionButton(title: "Xóa token của tài khoản này", filled: false, action: #selector(clearTokenTapped))
        )
        stack.addArrangedSubview(
            actionButton(title: "Tải lại trang", filled: false, action: #selector(reloadTapped))
        )
        stack.addArrangedSubview(
            actionButton(title: "Về trang chủ ChatGPT", filled: false, action: #selector(homeTapped))
        )

        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let versionLabel = UILabel()
        versionLabel.font = .preferredFont(forTextStyle: .caption1)
        versionLabel.textColor = .tertiaryLabel
        versionLabel.textAlignment = .center
        versionLabel.text = version.isEmpty ? "ChatGPTWebV15" : "ChatGPTWebV15 \(version)"
        stack.addArrangedSubview(versionLabel)
    }

    // MARK: - Rows

    private func rebuildAccountRows() {
        for view in accountStack.arrangedSubviews {
            accountStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (index, account) in state.accounts.enumerated() {
            let isCurrent = account.id == state.currentAccountID
            var config = UIButton.Configuration.gray()
            config.title = account.name
            config.subtitle = isCurrent ? "Đang dùng" : "Chạm để chuyển, tài khoản cũ vẫn đăng nhập"
            config.image = UIImage(systemName: isCurrent ? "checkmark.circle.fill" : "person.circle")
            config.imagePlacement = .leading
            config.imagePadding = 10
            config.contentInsets = NSDirectionalEdgeInsets(
                top: 10, leading: 14, bottom: 10, trailing: 14)
            let button = UIButton(configuration: config)
            button.contentHorizontalAlignment = .leading
            button.tag = index
            button.addTarget(self, action: #selector(accountTapped(_:)), for: .touchUpInside)
            if !isCurrent && !account.isDefault {
                let deleteButton = UIButton(type: .system)
                deleteButton.setImage(UIImage(systemName: "trash"), for: .normal)
                deleteButton.tintColor = .systemRed
                deleteButton.tag = index
                deleteButton.accessibilityLabel = "Xoá \(account.name)"
                deleteButton.addTarget(
                    self, action: #selector(deleteAccountTapped(_:)), for: .touchUpInside)
                deleteButton.widthAnchor.constraint(equalToConstant: 48).isActive = true
                let row = UIStackView(arrangedSubviews: [button, deleteButton])
                row.axis = .horizontal
                row.spacing = 4
                row.alignment = .center
                accountStack.addArrangedSubview(row)
            } else {
                accountStack.addArrangedSubview(button)
            }
        }
    }

    private func rebuildThemeRows() {
        for view in themeStack.arrangedSubviews {
            themeStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for (index, theme) in ChatTheme.allCases.enumerated() {
            var config = UIButton.Configuration.gray()
            config.title = theme.title
            config.image = circleImage(color: theme.swatchColor)
            config.imagePlacement = .leading
            config.imagePadding = 10
            config.contentInsets = NSDirectionalEdgeInsets(
                top: 10, leading: 14, bottom: 10, trailing: 14)
            if theme == state.chatTheme {
                config.subtitle = "Đang chọn"
            }
            let button = UIButton(configuration: config)
            button.contentHorizontalAlignment = .leading
            button.tag = index
            button.addTarget(self, action: #selector(themeTapped(_:)), for: .touchUpInside)
            themeStack.addArrangedSubview(button)
        }
    }

    private func circleImage(color: UIColor) -> UIImage {
        let size = CGSize(width: 22, height: 22)
        return UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
            UIColor.separator.setStroke()
            context.cgContext.strokeEllipse(
                in: CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 1))
        }
    }

    private func sectionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.text = text
        label.numberOfLines = 0
        return label
    }

    private func noteLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        label.text = text
        return label
    }

    private func styleSegmented(_ control: UISegmentedControl) {
        control.selectedSegmentTintColor = .systemBlue
        control.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        control.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    private func switchRow(title: String, subtitle: String, toggle: UISwitch) -> UIView {
        let labels = UIStackView()
        labels.axis = .vertical
        labels.spacing = 2
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .preferredFont(forTextStyle: .body)
        titleLabel.numberOfLines = 0
        let subtitleLabel = UILabel()
        subtitleLabel.text = subtitle
        subtitleLabel.font = .preferredFont(forTextStyle: .footnote)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 0
        labels.addArrangedSubview(titleLabel)
        labels.addArrangedSubview(subtitleLabel)
        let row = UIStackView(arrangedSubviews: [labels, toggle])
        row.axis = .horizontal
        row.spacing = 12
        row.alignment = .center
        return row
    }

    private func actionButton(title: String, filled: Bool, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.layer.cornerRadius = 12
        button.heightAnchor.constraint(equalToConstant: 50).isActive = true
        if filled {
            button.backgroundColor = .systemBlue
            button.setTitleColor(.white, for: .normal)
        } else {
            button.backgroundColor = .secondarySystemBackground
            button.setTitleColor(.label, for: .normal)
        }
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    // MARK: - Actions

    @objc private func modeChanged() {
        let index = modeControl.selectedSegmentIndex
        guard DisplayMode.allCases.indices.contains(index) else { return }
        let mode = DisplayMode.allCases[index]
        state.displayMode = mode
        modeDetailLabel.text = mode.detail
        callbacks.onDisplayModeChanged(mode)
    }

    @objc private func appearanceChanged() {
        let index = appearanceControl.selectedSegmentIndex
        guard AppearanceMode.allCases.indices.contains(index) else { return }
        let mode = AppearanceMode.allCases[index]
        state.appearanceMode = mode
        callbacks.onAppearanceChanged(mode)
    }

    @objc private func themeTapped(_ sender: UIButton) {
        guard ChatTheme.allCases.indices.contains(sender.tag) else { return }
        let theme = ChatTheme.allCases[sender.tag]
        state.chatTheme = theme
        rebuildThemeRows()
        callbacks.onChatThemeChanged(theme)
    }

    private func updateFontLabel() {
        fontValueLabel.text = "\(Int((Double(fontSlider.value) * 100).rounded()))%"
    }

    @objc private func fontChanged() {
        updateFontLabel()
        let scale = (Double(fontSlider.value) * 20).rounded() / 20
        state.fontScale = scale
        callbacks.onFontScaleChanged(scale)
    }

    @objc private func lightChanged() {
        let turns = turnOptions[turnsControl.selectedSegmentIndex]
        state.lightModeEnabled = lightSwitch.isOn
        state.visibleTurns = turns
        callbacks.onLightModeChanged(lightSwitch.isOn, turns)
    }

    @objc private func keepConnectionChanged() {
        state.keepConnectionEnabled = keepConnectionSwitch.isOn
        callbacks.onKeepConnectionChanged(keepConnectionSwitch.isOn)
    }

    @objc private func accountTapped(_ sender: UIButton) {
        guard state.accounts.indices.contains(sender.tag) else { return }
        let account = state.accounts[sender.tag]
        guard account.id != state.currentAccountID else { return }
        callbacks.onSwitchAccount(account.id)
        dismiss(animated: true)
    }

    @objc private func addAccountTapped() {
        let alert = UIAlertController(
            title: "Thêm tài khoản",
            message: "Đặt tên để phân biệt. App sẽ mở một trình duyệt riêng để anh đăng nhập tài khoản mới, tài khoản cũ vẫn giữ nguyên.",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "Ví dụ: Tài khoản phụ"
            field.autocapitalizationType = .words
        }
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        alert.addAction(UIAlertAction(title: "Thêm và đăng nhập", style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            self?.callbacks.onAddAccount(name)
            self?.dismiss(animated: true)
        })
        present(alert, animated: true)
    }

    @objc private func deleteAccountTapped(_ sender: UIButton) {
        guard state.accounts.indices.contains(sender.tag) else { return }
        let account = state.accounts[sender.tag]
        let alert = UIAlertController(
            title: "Xoá \(account.name)?",
            message: "Dữ liệu đăng nhập riêng của tài khoản này sẽ bị xoá khỏi máy. Các tài khoản khác không bị ảnh hưởng.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xoá tài khoản", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.callbacks.onDeleteAccount(account.id)
            self.state.accounts.removeAll { $0.id == account.id }
            self.rebuildAccountRows()
        })
        present(alert, animated: true)
    }

    private func refreshCacheSize() {
        callbacks.onRequestCacheSize { [weak self] text in
            self?.cacheSizeLabel.text = "Dung lượng hiện tại: \(text)"
        }
    }

    @objc private func clearCacheTapped() {
        let alert = UIAlertController(
            title: "Xoá cache?",
            message: "Chỉ xoá file tạm cho nhẹ app. Đăng nhập của mọi tài khoản vẫn giữ nguyên, trang sẽ tải lại.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xoá cache", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.cacheSizeLabel.text = "Đang xoá cache…"
            self.callbacks.onClearCache { [weak self] text in
                self?.cacheSizeLabel.text = "Dung lượng hiện tại: \(text)"
            }
        })
        present(alert, animated: true)
    }

    @objc private func saveTokenTapped() {
        let token = (tokenField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            let alert = UIAlertController(
                title: "Chưa có token",
                message: "Anh dán session token vào ô phía trên rồi bấm lưu.",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        callbacks.onSaveSessionCookie(token)
        dismiss(animated: true)
    }

    @objc private func clearTokenTapped() {
        callbacks.onClearSessionCookie()
        dismiss(animated: true)
    }

    @objc private func reloadTapped() {
        callbacks.onReload()
        dismiss(animated: true)
    }

    @objc private func homeTapped() {
        callbacks.onHome()
        dismiss(animated: true)
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }
}
