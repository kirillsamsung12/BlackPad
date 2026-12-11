import UIKit

final class LiveTypingTextView: UITextView, UITextViewDelegate {
    private static let vkBack: UInt16 = 0x08
    private static let vkReturn: UInt16 = 0x0D

    private var syncedText: String = ""
    private var suppressDiff = false

    private let placeholderLabel: UILabel = {
        let lbl = UILabel()
        lbl.text = "Печатай здесь — текст сразу летит на ПК..."
        lbl.font = .systemFont(ofSize: 16, weight: .regular)
        lbl.textColor = UIColor(white: 1.0, alpha: 0.35)
        lbl.numberOfLines = 1
        lbl.translatesAutoresizingMaskIntoConstraints = false
        return lbl
    }()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        setupStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupStyle() {
        backgroundColor = UIColor(white: 0.08, alpha: 0.92)
        textColor = .white
        tintColor = UIColor(red: 0.35, green: 0.88, blue: 0.50, alpha: 1.0)
        font = .systemFont(ofSize: 18, weight: .regular)
        layer.cornerRadius = 14
        layer.borderWidth = 1
        layer.borderColor = UIColor(white: 1.0, alpha: 0.12).cgColor
        textContainerInset = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
        keyboardAppearance = .dark
        autocorrectionType = .default
        spellCheckingType = .default
        returnKeyType = .default
        delegate = self

        addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            placeholderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 17),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16)
        ])
    }

    func clearPreviewOnly() {
        suppressDiff = true
        text = ""
        syncedText = ""
        placeholderLabel.isHidden = false
        suppressDiff = false
    }

    override func deleteBackward() {
        let wasEmpty = (text ?? "").isEmpty
        if wasEmpty {
            TransportClient.shared.sendReliable(PacketBuilder.specialKey(vkCode: Self.vkBack, action: .click))
        }
        super.deleteBackward()
    }

    func textViewDidChange(_ textView: UITextView) {
        let current = textView.text ?? ""
        placeholderLabel.isHidden = !current.isEmpty

        if suppressDiff || markedTextRange != nil {
            return
        }

        let oldChars = Array(syncedText)
        let newChars = Array(current)

        var prefixLen = 0
        let minLen = min(oldChars.count, newChars.count)
        while prefixLen < minLen && oldChars[prefixLen] == newChars[prefixLen] {
            prefixLen += 1
        }

        let deleteCount = oldChars.count - prefixLen
        if deleteCount > 0 {
            for _ in 0..<deleteCount {
                TransportClient.shared.sendReliable(PacketBuilder.specialKey(vkCode: Self.vkBack, action: .click))
            }
        }

        if prefixLen < newChars.count {
            let inserted = String(newChars[prefixLen...])
            sendInsertedText(inserted)
        }

        syncedText = current
    }

    private func sendInsertedText(_ text: String) {
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() {
            if !part.isEmpty, let packet = PacketBuilder.textUnicode(String(part)) {
                TransportClient.shared.sendReliable(packet)
            }
            if index < parts.count - 1 {
                TransportClient.shared.sendReliable(PacketBuilder.specialKey(vkCode: Self.vkReturn, action: .click))
            }
        }
    }
}
