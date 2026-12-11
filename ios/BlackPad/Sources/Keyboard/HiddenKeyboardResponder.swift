import UIKit

final class HiddenKeyboardResponder: UIView, UIKeyInput {
    private static let vkBack: UInt16 = 0x08
    private static let vkReturn: UInt16 = 0x0D

    var hasText: Bool { true }

    override var canBecomeFirstResponder: Bool { true }

    var keyboardAppearance: UIKeyboardAppearance = .dark
    var autocorrectionType: UITextAutocorrectionType = .no
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no

    func insertText(_ text: String) {
        if text == "\n" {
            TransportClient.shared.send(PacketBuilder.specialKey(vkCode: Self.vkReturn, action: .click))
        } else if let packet = PacketBuilder.textUnicode(text) {
            TransportClient.shared.send(packet)
        }
    }

    func deleteBackward() {
        TransportClient.shared.send(PacketBuilder.specialKey(vkCode: Self.vkBack, action: .click))
    }
}
