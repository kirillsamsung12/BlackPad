import Foundation

enum PacketBuilder {
    private static let magic0: UInt8 = 0x42 // 'B'
    private static let magic1: UInt8 = 0x50 // 'P'
    private static let version: UInt8 = 0x01

    enum MouseButton: UInt8 {
        case left = 0
        case right = 1
        case middle = 2
    }

    enum ButtonAction: UInt8 {
        case up = 0
        case down = 1
        case click = 2
    }

    enum GestureID: UInt8 {
        case swipeUp3 = 1
        case swipeDown3 = 2
        case swipeLeft3 = 3
        case swipeRight3 = 4
        case swipeLeft4 = 5
        case swipeRight4 = 6
        case tap3 = 7
    }

    private static func header(_ type: UInt8, capacity: Int) -> Data {
        var data = Data(capacity: capacity)
        data.append(magic0)
        data.append(magic1)
        data.append(version)
        data.append(type)
        return data
    }

    private static func appendFloat32(_ data: inout Data, _ value: Float) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    static func mouseMove(dx: Float, dy: Float) -> Data {
        var data = header(0x01, capacity: 12)
        appendFloat32(&data, dx)
        appendFloat32(&data, dy)
        return data
    }

    static func mouseButton(_ button: MouseButton, action: ButtonAction) -> Data {
        var data = header(0x02, capacity: 6)
        data.append(button.rawValue)
        data.append(action.rawValue)
        return data
    }

    static func scroll(dx: Float, dy: Float) -> Data {
        var data = header(0x03, capacity: 12)
        appendFloat32(&data, dx)
        appendFloat32(&data, dy)
        return data
    }

    static func pinchZoom(delta: Float) -> Data {
        var data = header(0x04, capacity: 8)
        appendFloat32(&data, delta)
        return data
    }

    static func gesture(_ id: GestureID) -> Data {
        var data = header(0x05, capacity: 5)
        data.append(id.rawValue)
        return data
    }

    static func textUnicode(_ text: String) -> Data? {
        guard let utf16 = text.data(using: .utf16LittleEndian), utf16.count <= Int(UInt16.max) else {
            return nil
        }
        var data = header(0x06, capacity: 6 + utf16.count)
        appendUInt16(&data, UInt16(utf16.count))
        data.append(utf16)
        return data
    }

    static func specialKey(vkCode: UInt16, action: ButtonAction = .click) -> Data {
        var data = header(0x07, capacity: 7)
        appendUInt16(&data, vkCode)
        data.append(action.rawValue)
        return data
    }

    static func ping() -> Data {
        header(0x08, capacity: 4)
    }
}
