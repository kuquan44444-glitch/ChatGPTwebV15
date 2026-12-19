import UIKit

/// Settings sheet reached from the floating gear button.
///
/// The button and this sheet are native, so they stay inside the safe area
/// and remain tappable even when the web page itself is still loading.
final class SettingsViewController: UIViewController {

    private let onDisplayModeChanged: (DisplayMode) -> Void
    private let onSaveSessionCookie: (String) -> Void
    private let onClearSessionCookie: () -> Void
    private let onReload: () -> Void
    private let hasSessionCookie: Bool
    private let initialDisplayMode: DisplayMode

    private let modeControl = UISegmentedControl(items: DisplayMode.allCases.map { $0.title })
    private let modeDetailLabel = UILabel()
    private let tokenField = UITextField()
    private let tokenStatusLabel = UILabel()

    init(
        displayMode: DisplayMode,
        hasSessionCookie: Bool,
        onDisplayModeChanged: @escaping (DisplayMode) -> Void,
        onSaveSessionCookie: @escaping (String) -> Void,
        onClearSessionCookie: @escaping () -> Void,
        onReload: @escaping () -> Void
    ) {
        self.hasSessionCookie = hasSessionCookie
        self.initialDisplayMode = displayMode
        self.onDisplayModeChanged = onDisplayModeChanged
        self.onSaveSessionCookie = onSaveSessionCookie
        self.onClearSessionCookie = onClearSessionCookie
        self.onReload = onReload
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
    }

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

        stack.addArrangedSubview(sectionLabel("Chế độ hiển thị"))

        modeControl.selectedSegmentIndex =
            DisplayMode.allCases.firstIndex(of: initialDisplayMode) ?? 0
        modeDetailLabel.text = initialDisplayMode.detail
        modeControl.selectedSegmentTintColor = .systemBlue
        modeControl.setTitleTextAttributes([.foregroundColor: UIColor.white], for: .selected)
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)
        modeControl.heightAnchor.constraint(equalToConstant: 44).isActive = true
        stack.addArrangedSubview(modeControl)

        modeDetailLabel.font = .preferredFont(forTextStyle: .footnote)
        modeDetailLabel.textColor = .secondaryLabel
        modeDetailLabel.numberOfLines = 0
        stack.addArrangedSubview(modeDetailLabel)

        stack.addArrangedSubview(sectionLabel("Đăng nhập bằng session token"))

        tokenStatusLabel.font = .preferredFont(forTextStyle: .footnote)
        tokenStatusLabel.textColor = .secondaryLabel
        tokenStatusLabel.numberOfLines = 0
        tokenStatusLabel.text = hasSessionCookie
            ? "Đã có token được lưu trong app. Dán token mới bên dưới nếu muốn thay tài khoản."
            : "Chưa có token. Anh có thể đăng nhập trực tiếp trên trang ChatGPT, hoặc dán session token nếu trang đăng nhập bị lỗi."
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

        let tokenHint = UILabel()
        tokenHint.font = .preferredFont(forTextStyle: .caption1)
        tokenHint.textColor = .tertiaryLabel
        tokenHint.numberOfLines = 0
        tokenHint.text = "Token chỉ lưu trên máy này. Không gửi token cho người khác."
        stack.addArrangedSubview(tokenHint)

        stack.addArrangedSubview(
            actionButton(title: "Lưu token và tải lại", filled: true, action: #selector(saveTokenTapped))
        )
        stack.addArrangedSubview(
            actionButton(title: "Xóa token đã lưu", filled: false, action: #selector(clearTokenTapped))
        )
        stack.addArrangedSubview(
            actionButton(title: "Tải lại trang", filled: false, action: #selector(reloadTapped))
        )

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let versionLabel = UILabel()
        versionLabel.font = .preferredFont(forTextStyle: .caption1)
        versionLabel.textColor = .tertiaryLabel
        versionLabel.textAlignment = .center
        versionLabel.text = version.isEmpty ? "ChatGPTWebV15" : "ChatGPTWebV15 \(version)"
        stack.addArrangedSubview(versionLabel)
    }

    private func sectionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .headline)
        label.text = text
        label.numberOfLines = 0
        return label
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

    @objc private func modeChanged() {
        let index = modeControl.selectedSegmentIndex
        guard DisplayMode.allCases.indices.contains(index) else { return }
        let mode = DisplayMode.allCases[index]
        modeDetailLabel.text = mode.detail
        onDisplayModeChanged(mode)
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
        onSaveSessionCookie(token)
        dismiss(animated: true)
    }

    @objc private func clearTokenTapped() {
        onClearSessionCookie()
        dismiss(animated: true)
    }

    @objc private func reloadTapped() {
        onReload()
        dismiss(animated: true)
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }
}
