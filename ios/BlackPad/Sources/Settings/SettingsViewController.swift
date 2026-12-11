import UIKit

final class SettingsViewController: UIViewController {
    private let onUpdate: () -> Void

    private let ipField: UITextField = {
        let tf = UITextField()
        tf.placeholder = "Автопоиск (или IP, напр. 192.168.1.50)"
        tf.keyboardType = .decimalPad
        tf.borderStyle = .roundedRect
        tf.backgroundColor = UIColor(white: 0.15, alpha: 1)
        tf.textColor = .white
        return tf
    }()

    private let bgSwitch = UISwitch()
    private let naturalScrollSwitch = UISwitch()
    private let cursorSlider = UISlider()
    private let scrollSlider = UISlider()

    init(onUpdate: @escaping () -> Void) {
        self.onUpdate = onUpdate
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "BlackPad"
        view.backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.09, alpha: 1)

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Готово",
            style: .done,
            target: self,
            action: #selector(saveAndClose)
        )

        let t = TransportClient.shared
        ipField.text = t.manualIP
        bgSwitch.isOn = t.darkGrayBackground
        naturalScrollSwitch.isOn = t.naturalScroll

        cursorSlider.minimumValue = 0.5
        cursorSlider.maximumValue = 3.0
        cursorSlider.value = t.cursorSpeed

        scrollSlider.minimumValue = 0.4
        scrollSlider.maximumValue = 2.5
        scrollSlider.value = t.scrollSpeed

        let stack = UIStackView(arrangedSubviews: [
            makeLabel("Статус: \(t.statusText)"),
            makeLabel("IP компьютера (пусто = автопоиск)"),
            ipField,
            makeRow("Тёмно-серый фон (вместо чёрного)", bgSwitch),
            makeRow("Натуральный скролл (как на Mac)", naturalScrollSwitch),
            makeLabel("Скорость курсора"),
            cursorSlider,
            makeLabel("Скорость скролла"),
            scrollSlider
        ])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20)
        ])
    }

    private func makeLabel(_ text: String) -> UILabel {
        let lbl = UILabel()
        lbl.text = text
        lbl.textColor = UIColor(white: 0.85, alpha: 1)
        lbl.font = .systemFont(ofSize: 14, weight: .medium)
        return lbl
    }

    private func makeRow(_ title: String, _ control: UIView) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [makeLabel(title), control])
        row.axis = .horizontal
        row.alignment = .center
        row.distribution = .equalSpacing
        return row
    }

    @objc private func saveAndClose() {
        let t = TransportClient.shared
        t.manualIP = ipField.text ?? ""
        t.darkGrayBackground = bgSwitch.isOn
        t.naturalScroll = naturalScrollSwitch.isOn
        t.cursorSpeed = cursorSlider.value
        t.scrollSpeed = scrollSlider.value
        t.reconnect()
        onUpdate()
        dismiss(animated: true)
    }
}
