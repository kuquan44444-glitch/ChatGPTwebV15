import UIKit

struct SettingsState {
    var displayMode: DisplayMode
    var appearanceMode: AppearanceMode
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
    var onDiagnose: (@escaping (String) -> Void) -> Void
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
    private let fontSlider = UISlider()
    private let fontValueLabel = UILabel()
    private let lightSwitch = UISwitch()
    private let turnsControl = UISegmentedControl(items: ["12", "20", "40"])
    private let keepConnectionSwitch = UISwitch()
    private let cacheSizeLabel = UILabel()
    private let tokenField = UITextField()
    private let tokenStatusLabel = UILabel()
    private var toastView: UIVisualEffectView?
    private var toastTimer: Timer?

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
        view.backgroundColor = .systemGroupedBackground
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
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
        stack.spacing = 16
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
        stack.addArrangedSubview(sectionHeader("Chế độ hiển thị", icon: "rectangle.on.rectangle", color: .systemBlue))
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
        stack.addArrangedSubview(sectionHeader("Tài khoản", icon: "person.crop.circle.fill", color: .systemIndigo))
        stack.addArrangedSubview(noteLabel(
            state.multiAccountPersistent
                ? "Mỗi tài khoản là một hồ sơ trình duyệt riêng: phiên đăng nhập, cookie và cache tách hẳn như một máy khác. Thêm tài khoản sẽ mở thẳng trang đăng nhập ChatGPT trong hồ sơ mới, tài khoản cũ vẫn giữ nguyên."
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
        stack.addArrangedSubview(sectionHeader("Giao diện", icon: "paintpalette.fill", color: .systemPurple))
        appearanceControl.selectedSegmentIndex =
            AppearanceMode.allCases.firstIndex(of: state.appearanceMode) ?? 0
        styleSegmented(appearanceControl)
        appearanceControl.addTarget(
            self, action: #selector(appearanceChanged), for: .valueChanged)
        stack.addArrangedSubview(appearanceControl)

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
        stack.addArrangedSubview(sectionHeader("Hiệu năng", icon: "bolt.fill", color: .systemOrange))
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
        stack.addArrangedSubview(sectionHeader("Bộ nhớ đệm", icon: "internaldrive.fill", color: .systemTeal))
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
        stack.addArrangedSubview(sectionHeader("Đăng nhập bằng session token", icon: "key.fill", color: .systemGreen))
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
        stack.addArrangedSubview(
            actionButton(title: "Chẩn đoán giao diện Dot", filled: false, action: #selector(diagnoseTapped))
        )

        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let versionLabel = UILabel()
        versionLabel.font = .preferredFont(forTextStyle: .caption1)
        versionLabel.textColor = .tertiaryLabel
        versionLabel.textAlignment = .center
        let majorVersion = version.split(separator: ".").first.map(String.init) ?? version
        versionLabel.text = version.isEmpty
            ? "ChatGPTWebV15"
            : "ChatGPTWebV15 · Phiên bản v\(majorVersion) (build \(build))"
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
            var config = UIButton.Configuration.tinted()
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

    private func sectionHeader(_ text: String, icon: String, color: UIColor) -> UIView {
        let iconView = UIImageView(image: UIImage(systemName: icon))
        iconView.tintColor = .white
        iconView.contentMode = .center
        iconView.backgroundColor = color
        iconView.layer.cornerRadius = 8
        iconView.layer.cornerCurve = .continuous
        iconView.clipsToBounds = true
        iconView.widthAnchor.constraint(equalToConstant: 30).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 30).isActive = true
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .title3)
        label.text = text
        label.numberOfLines = 0
        let row = UIStackView(arrangedSubviews: [iconView, label])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        return row
    }

    /// Glass toast so every change is visibly confirmed, iOS-style.
    private func showToast(_ message: String) {
        toastTimer?.invalidate()
        toastView?.removeFromSuperview()
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        blur.layer.cornerRadius = 22
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        icon.tintColor = .systemGreen
        icon.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.text = message
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(icon)
        blur.contentView.addSubview(label)
        view.addSubview(blur)
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            blur.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            blur.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            blur.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
            icon.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            icon.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14),
            label.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -10)
        ])
        blur.alpha = 0
        blur.transform = CGAffineTransform(translationX: 0, y: -12)
        UIView.animate(withDuration: 0.25) {
            blur.alpha = 1
            blur.transform = .identity
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        toastView = blur
        toastTimer = Timer.scheduledTimer(withTimeInterval: 2.2, repeats: false) { [weak self] _ in
            guard let self = self, let toast = self.toastView else { return }
            UIView.animate(withDuration: 0.25, animations: { toast.alpha = 0 }) { _ in
                toast.removeFromSuperview()
                if self.toastView === toast { self.toastView = nil }
            }
        }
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
        control.backgroundColor = .tertiarySystemGroupedBackground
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
        button.layer.cornerRadius = 16
        button.layer.cornerCurve = .continuous
        button.heightAnchor.constraint(equalToConstant: 50).isActive = true
        if filled {
            button.backgroundColor = .systemBlue
            button.setTitleColor(.white, for: .normal)
        } else {
            button.backgroundColor = .secondarySystemGroupedBackground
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
        showToast(mode == .pc
            ? "Đã chuyển sang PC, trang đang tải lại"
            : "Đã chuyển sang Mobile, trang đang tải lại")
    }

    @objc private func appearanceChanged() {
        let index = appearanceControl.selectedSegmentIndex
        guard AppearanceMode.allCases.indices.contains(index) else { return }
        let mode = AppearanceMode.allCases[index]
        state.appearanceMode = mode
        callbacks.onAppearanceChanged(mode)
        showToast("Đã đổi giao diện: \(mode.title), chat đang tải lại")
    }

    private func updateFontLabel() {
        fontValueLabel.text = "\(Int((Double(fontSlider.value) * 100).rounded()))%"
    }

    @objc private func fontChanged() {
        updateFontLabel()
        let scale = (Double(fontSlider.value) * 20).rounded() / 20
        state.fontScale = scale
        callbacks.onFontScaleChanged(scale)
        showToast("Cỡ chữ \(Int((scale * 100).rounded()))%")
    }

    @objc private func lightChanged() {
        let turns = turnOptions[turnsControl.selectedSegmentIndex]
        state.lightModeEnabled = lightSwitch.isOn
        state.visibleTurns = turns
        callbacks.onLightModeChanged(lightSwitch.isOn, turns)
        showToast(lightSwitch.isOn
            ? "Chế độ nhẹ đang bật, hiện \(turns) lượt tin"
            : "Chế độ nhẹ đã tắt")
    }

    @objc private func keepConnectionChanged() {
        state.keepConnectionEnabled = keepConnectionSwitch.isOn
        callbacks.onKeepConnectionChanged(keepConnectionSwitch.isOn)
        showToast(keepConnectionSwitch.isOn
            ? "Giữ kết nối khi chuyển app: đang bật"
            : "Giữ kết nối khi chuyển app: đã tắt")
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
            message: "Đặt tên để phân biệt. App sẽ mở trang đăng nhập ChatGPT trong một hồ sơ riêng, phiên và cache tách hẳn với tài khoản cũ.",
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
            self.showToast("Đã xoá \(account.name)")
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
                self?.showToast("Đã xoá cache, đăng nhập vẫn giữ nguyên")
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

    @objc private func diagnoseTapped() {
        callbacks.onDiagnose { [weak self] report in
            guard let self = self else { return }
            let alert = UIAlertController(
                title: "Chẩn đoán Dot",
                message: report,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Sao chép", style: .default) { _ in
                UIPasteboard.general.string = report
            })
            alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
            self.present(alert, animated: true)
        }
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }
}
