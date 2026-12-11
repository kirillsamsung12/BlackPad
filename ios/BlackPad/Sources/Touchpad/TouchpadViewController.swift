import UIKit

final class TouchpadViewController: UIViewController {
    private let surfaceView = TouchpadSurfaceView()
    private let keyboardResponder = HiddenKeyboardResponder()

    private let statusLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = UIColor(white: 1.0, alpha: 0.55)
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }()

    private let keyboardBar: UIStackView = {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alpha = 0
        stack.isHidden = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var statusHideWorkItem: DispatchWorkItem?
    private var isKeyboardVisible = false

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        isKeyboardVisible ? .allButUpsideDown : .landscape
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        forceLandscapeIfNeeded()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyBackgroundColor()

        surfaceView.translatesAutoresizingMaskIntoConstraints = false
        surfaceView.onToggleKeyboard = { [weak self] in
            self?.toggleKeyboard()
        }
        view.addSubview(surfaceView)

        keyboardResponder.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        keyboardResponder.alpha = 0.01
        view.addSubview(keyboardResponder)

        view.addSubview(statusLabel)
        setupKeyboardBar()

        NSLayoutConstraint.activate([
            surfaceView.topAnchor.constraint(equalTo: view.topAnchor),
            surfaceView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            surfaceView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            surfaceView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),

            keyboardBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            keyboardBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14)
        ])

        TransportClient.shared.onStatusChange = { [weak self] text in
            self?.showTransientStatus(text)
        }
        TransportClient.shared.start()
        showTransientStatus(TransportClient.shared.statusText)
    }

    private func setupKeyboardBar() {
        let settingsBtn = makePillButton(title: "Настройки", action: #selector(openSettings))
        let hideBtn = makePillButton(title: "Скрыть", action: #selector(hideKeyboard))
        keyboardBar.addArrangedSubview(settingsBtn)
        keyboardBar.addArrangedSubview(hideBtn)
        view.addSubview(keyboardBar)
    }

    private func makePillButton(title: String, action: Selector) -> UIButton {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = UIColor(white: 0.16, alpha: 0.9)
        config.baseForegroundColor = UIColor(white: 0.9, alpha: 1.0)
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = UIFont.systemFont(ofSize: 13, weight: .medium)
            return out
        }
        let button = UIButton(configuration: config)
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    func applyBackgroundColor() {
        let color: UIColor = TransportClient.shared.darkGrayBackground
            ? UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
            : .black
        view.backgroundColor = color
        surfaceView.backgroundColor = color
    }

    private func toggleKeyboard() {
        if isKeyboardVisible {
            hideKeyboard()
        } else {
            showKeyboard()
        }
    }

    private func forceLandscapeIfNeeded() {
        setNeedsUpdateOfSupportedInterfaceOrientations()
        view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { _ in }
    }

    private func showKeyboard() {
        isKeyboardVisible = true
        setNeedsUpdateOfSupportedInterfaceOrientations()
        keyboardResponder.becomeFirstResponder()
        keyboardBar.isHidden = false
        UIView.animate(withDuration: 0.2) {
            self.keyboardBar.alpha = 1
        }
    }

    @objc private func hideKeyboard() {
        isKeyboardVisible = false
        keyboardResponder.resignFirstResponder()
        forceLandscapeIfNeeded()
        UIView.animate(withDuration: 0.2, animations: {
            self.keyboardBar.alpha = 0
        }, completion: { _ in
            self.keyboardBar.isHidden = true
        })
    }

    @objc private func openSettings() {
        let settingsVC = SettingsViewController { [weak self] in
            self?.applyBackgroundColor()
        }
        let nav = UINavigationController(rootViewController: settingsVC)
        nav.overrideUserInterfaceStyle = .dark
        present(nav, animated: true)
    }

    private func showTransientStatus(_ text: String) {
        statusHideWorkItem?.cancel()
        statusLabel.text = text
        UIView.animate(withDuration: 0.15) {
            self.statusLabel.alpha = 1
        }
        let item = DispatchWorkItem { [weak self] in
            UIView.animate(withDuration: 0.4) {
                self?.statusLabel.alpha = 0
            }
        }
        statusHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
    }
}
