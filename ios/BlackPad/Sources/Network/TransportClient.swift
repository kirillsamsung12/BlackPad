import Foundation
import Network

final class TransportClient {
    static let shared = TransportClient()

    private enum Keys {
        static let manualIP = "blackpad.manualIP"
        static let cursorSpeed = "blackpad.cursorSpeed"
        static let scrollSpeed = "blackpad.scrollSpeed"
        static let naturalScroll = "blackpad.naturalScroll"
        static let darkGrayBackground = "blackpad.darkGrayBackground"
    }

    static let dataPort: UInt16 = 42420
    static let discoveryPort: UInt16 = 42421

    private let queue = DispatchQueue(label: "com.blackpad.transport", qos: .userInteractive)
    private var udpConnection: NWConnection?
    private var tcpConnection: NWConnection?
    private var usbListener: NWListener?
    private var usbClient: NWConnection?
    private var discoveryTimer: Timer?

    private(set) var discoveredIP: String?
    private(set) var statusText: String = "Поиск ПК..." {
        didSet {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onStatusChange?(self.statusText)
            }
        }
    }

    var onStatusChange: ((String) -> Void)?

    var manualIP: String {
        get { UserDefaults.standard.string(forKey: Keys.manualIP) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.manualIP) }
    }

    var cursorSpeed: Float {
        get {
            let v = UserDefaults.standard.float(forKey: Keys.cursorSpeed)
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: Keys.cursorSpeed) }
    }

    var scrollSpeed: Float {
        get {
            let v = UserDefaults.standard.float(forKey: Keys.scrollSpeed)
            return v > 0 ? v : 1.0
        }
        set { UserDefaults.standard.set(newValue, forKey: Keys.scrollSpeed) }
    }

    var naturalScroll: Bool {
        get {
            if UserDefaults.standard.object(forKey: Keys.naturalScroll) == nil { return true }
            return UserDefaults.standard.bool(forKey: Keys.naturalScroll)
        }
        set { UserDefaults.standard.set(newValue, forKey: Keys.naturalScroll) }
    }

    var darkGrayBackground: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.darkGrayBackground) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.darkGrayBackground) }
    }

    private init() {}

    func start() {
        startUsbTcpServer()
        reconnect()
        startDiscoveryLoop()
    }

    func reconnect() {
        let target = manualIP.isEmpty ? discoveredIP : manualIP
        if let ip = target, !ip.isEmpty {
            connectUDP(to: ip)
        } else {
            discoverOnce()
        }
    }

    func send(_ packet: Data) {
        queue.async { [weak self] in
            guard let self else { return }
            if let usb = self.usbClient, usb.state == .ready {
                self.sendLengthPrefixed(packet, over: usb)
                return
            }

            if let udp = self.udpConnection, udp.state == .ready {
                udp.send(content: packet, completion: .idempotent)
            }
        }
    }

    func sendReliable(_ packet: Data) {
        queue.async { [weak self] in
            guard let self else { return }
            if let usb = self.usbClient, usb.state == .ready {
                self.sendLengthPrefixed(packet, over: usb)
                return
            }

            if let tcp = self.tcpConnection, tcp.state == .ready {
                self.sendLengthPrefixed(packet, over: tcp)
                return
            }

            if let udp = self.udpConnection, udp.state == .ready {
                udp.send(content: packet, completion: .idempotent)
            }
        }
    }

    private func sendLengthPrefixed(_ packet: Data, over connection: NWConnection) {
        var framed = Data(capacity: 2 + packet.count)
        var len = UInt16(packet.count).littleEndian
        withUnsafeBytes(of: &len) { framed.append(contentsOf: $0) }
        framed.append(packet)
        connection.send(content: framed, completion: .idempotent)
    }

    private func connectUDP(to hostString: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.udpConnection?.cancel()

            let host = NWEndpoint.Host(hostString)
            guard let port = NWEndpoint.Port(rawValue: Self.dataPort) else { return }
            let params = NWParameters.udp
            params.allowLocalEndpointReuse = true
            params.serviceClass = .interactiveVoice

            let conn = NWConnection(host: host, port: port, using: params)
            conn.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if self.usbClient == nil {
                        self.statusText = "Wi-Fi: \(hostString)"
                    }
                    self.send(PacketBuilder.ping())
                case .failed:
                    if self.usbClient == nil {
                        self.statusText = "Нет связи с \(hostString)"
                    }
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
            self.udpConnection = conn
        }
        connectTCP(to: hostString)
    }

    private func connectTCP(to hostString: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.tcpConnection?.cancel()

            let host = NWEndpoint.Host(hostString)
            guard let port = NWEndpoint.Port(rawValue: Self.dataPort) else { return }
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = true
            params.serviceClass = .interactiveVoice

            let conn = NWConnection(host: host, port: port, using: params)
            conn.start(queue: self.queue)
            self.tcpConnection = conn
        }
    }

    private func startUsbTcpServer() {
        queue.async { [weak self] in
            guard let self, self.usbListener == nil else { return }
            guard let port = NWEndpoint.Port(rawValue: Self.dataPort) else { return }
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcpOptions)
            params.allowLocalEndpointReuse = true

            guard let listener = try? NWListener(using: params, on: port) else { return }
            listener.newConnectionHandler = { [weak self] conn in
                guard let self else { return }
                self.usbClient?.cancel()
                self.usbClient = conn
                conn.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.statusText = "Подключено (USB)"
                    case .failed, .cancelled:
                        if self.usbClient === conn {
                            self.usbClient = nil
                            if let ip = self.manualIP.isEmpty ? self.discoveredIP : self.manualIP {
                                self.statusText = "Wi-Fi: \(ip)"
                            } else {
                                self.statusText = "Поиск ПК..."
                            }
                        }
                    default:
                        break
                    }
                }
                conn.start(queue: self.queue)
            }
            listener.start(queue: self.queue)
            self.usbListener = listener
        }
    }

    private func startDiscoveryLoop() {
        DispatchQueue.main.async { [weak self] in
            self?.discoveryTimer?.invalidate()
            self?.discoveryTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                guard let self else { return }
                if self.usbClient == nil && self.manualIP.isEmpty && self.discoveredIP == nil {
                    self.discoverOnce()
                }
            }
        }
        discoverOnce()
    }

    private func discoverOnce() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let sock = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            defer { close(sock) }

            var broadcast: Int32 = 1
            setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))

            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = Self.discoveryPort.bigEndian
            addr.sin_addr.s_addr = INADDR_BROADCAST

            let query = Array("BLACKPAD_DISCOVER".utf8)
            _ = query.withUnsafeBytes { ptr in
                withUnsafePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(sock, ptr.baseAddress, query.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }

            var buf = [UInt8](repeating: 0, count: 256)
            var fromAddr = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let received = withUnsafeMutablePointer(to: &fromAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    recvfrom(sock, &buf, buf.count, 0, sa, &fromLen)
                }
            }

            if received > 0,
               let text = String(bytes: buf[..<received], encoding: .ascii),
               text.hasPrefix("BLACKPAD_HERE|") {
                let ipString = String(cString: inet_ntoa(fromAddr.sin_addr))
                self.discoveredIP = ipString
                self.connectUDP(to: ipString)
            }
        }
    }
}
