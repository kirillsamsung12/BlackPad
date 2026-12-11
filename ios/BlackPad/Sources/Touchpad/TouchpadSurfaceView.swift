import UIKit

final class TouchpadSurfaceView: UIView {
    var onToggleKeyboard: (() -> Void)?

    private struct TouchRecord {
        let startPoint: CGPoint
        var lastPoint: CGPoint
        let startTime: CFTimeInterval
    }

    private var activeTouches: [ObjectIdentifier: TouchRecord] = [:]
    private var maxFingerCountInSession = 0
    private var sessionMovedTooFar = false
    private var gestureTriggeredInSession = false

    private var lastTapEndTime: CFTimeInterval = 0
    private var isDragging = false

    private var initialPinchDistance: CGFloat?
    private var scrollVelocity = CGPoint.zero
    private var displayLink: CADisplayLink?

    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isExclusiveTouch = true
        haptic.prepare()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopInertia()
        let now = CACurrentMediaTime()

        if activeTouches.isEmpty {
            maxFingerCountInSession = 0
            sessionMovedTooFar = false
            gestureTriggeredInSession = false
            initialPinchDistance = nil

            if touches.count == 1 && (now - lastTapEndTime) < 0.25 {
                isDragging = true
                TransportClient.shared.send(PacketBuilder.mouseButton(.left, action: .down))
            }
        }

        for touch in touches {
            let pt = touch.location(in: self)
            activeTouches[ObjectIdentifier(touch)] = TouchRecord(startPoint: pt, lastPoint: pt, startTime: now)
        }

        maxFingerCountInSession = max(maxFingerCountInSession, activeTouches.count)

        if activeTouches.count == 2 {
            initialPinchDistance = twoFingerDistance()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let count = activeTouches.count
        guard count > 0 else { return }

        if count == 1, let touch = touches.first {
            let key = ObjectIdentifier(touch)
            guard var record = activeTouches[key] else { return }

            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            var totalDx: CGFloat = 0
            var totalDy: CGFloat = 0

            for sample in samples {
                let pt = sample.location(in: self)
                totalDx += pt.x - record.lastPoint.x
                totalDy += pt.y - record.lastPoint.y
                record.lastPoint = pt
            }

            if hypot(record.lastPoint.x - record.startPoint.x, record.lastPoint.y - record.startPoint.y) > 8 {
                sessionMovedTooFar = true
            }
            activeTouches[key] = record

            let speed = hypot(totalDx, totalDy)
            let accel = 1.0 + min(speed / 18.0, 1.8)
            let scale = CGFloat(TransportClient.shared.cursorSpeed) * accel
            TransportClient.shared.send(PacketBuilder.mouseMove(dx: Float(totalDx * scale), dy: Float(totalDy * scale)))
            return
        }

        var sumDx: CGFloat = 0
        var sumDy: CGFloat = 0
        var movedCount = 0

        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard var record = activeTouches[key] else { continue }
            let pt = touch.location(in: self)
            sumDx += pt.x - record.lastPoint.x
            sumDy += pt.y - record.lastPoint.y
            record.lastPoint = pt
            activeTouches[key] = record
            movedCount += 1

            if hypot(pt.x - record.startPoint.x, pt.y - record.startPoint.y) > 12 {
                sessionMovedTooFar = true
            }
        }

        guard movedCount > 0 else { return }
        let avgDx = sumDx / CGFloat(movedCount)
        let avgDy = sumDy / CGFloat(movedCount)

        if count == 2 {
            if let startDist = initialPinchDistance, let currentDist = twoFingerDistance() {
                let distDelta = currentDist - startDist
                if abs(distDelta) > 16 {
                    initialPinchDistance = currentDist
                    TransportClient.shared.send(PacketBuilder.pinchZoom(delta: Float(distDelta * 0.04)))
                    return
                }
            }

            let sign: CGFloat = TransportClient.shared.naturalScroll ? 1.0 : -1.0
            let s = CGFloat(TransportClient.shared.scrollSpeed) * sign
            let sx = Float(avgDx * s)
            let sy = Float(avgDy * s)
            scrollVelocity = CGPoint(x: avgDx * s, y: avgDy * s)
            TransportClient.shared.send(PacketBuilder.scroll(dx: sx, dy: sy))
        } else if (count == 3 || count == 4), !gestureTriggeredInSession {
            if let avgDisp = averageDisplacementFromStart() {
                let threshold: CGFloat = 44
                if abs(avgDisp.x) > threshold || abs(avgDisp.y) > threshold {
                    gestureTriggeredInSession = true
                    haptic.impactOccurred()

                    if count == 3 {
                        if abs(avgDisp.y) >= abs(avgDisp.x) {
                            let id: PacketBuilder.GestureID = avgDisp.y < 0 ? .swipeUp3 : .swipeDown3
                            TransportClient.shared.send(PacketBuilder.gesture(id))
                        } else {
                            let id: PacketBuilder.GestureID = avgDisp.x < 0 ? .swipeLeft3 : .swipeRight3
                            TransportClient.shared.send(PacketBuilder.gesture(id))
                        }
                    } else if count == 4 && abs(avgDisp.x) > abs(avgDisp.y) {
                        let id: PacketBuilder.GestureID = avgDisp.x < 0 ? .swipeLeft4 : .swipeRight4
                        TransportClient.shared.send(PacketBuilder.gesture(id))
                    }
                }
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        handleTouchesFinished(touches, cancelled: true)
    }

    private func handleTouchesFinished(_ touches: Set<UITouch>, cancelled: Bool) {
        let now = CACurrentMediaTime()
        var minStartTime = now
        for touch in touches {
            if let rec = activeTouches.removeValue(forKey: ObjectIdentifier(touch)) {
                minStartTime = min(minStartTime, rec.startTime)
            }
        }

        if activeTouches.isEmpty {
            if isDragging {
                isDragging = false
                TransportClient.shared.send(PacketBuilder.mouseButton(.left, action: .up))
                return
            }

            if !cancelled && !sessionMovedTooFar && !gestureTriggeredInSession && (now - minStartTime) < 0.25 {
                switch maxFingerCountInSession {
                case 1:
                    lastTapEndTime = now
                    TransportClient.shared.send(PacketBuilder.mouseButton(.left, action: .click))
                case 2:
                    TransportClient.shared.send(PacketBuilder.mouseButton(.right, action: .click))
                case 3:
                    TransportClient.shared.send(PacketBuilder.gesture(.tap3))
                case 4:
                    haptic.impactOccurred()
                    onToggleKeyboard?()
                default:
                    break
                }
            } else if maxFingerCountInSession == 2 && (abs(scrollVelocity.x) > 1.2 || abs(scrollVelocity.y) > 1.2) {
                startInertia()
            }
        }
    }

    private func twoFingerDistance() -> CGFloat? {
        let pts = activeTouches.values.map(\.lastPoint)
        guard pts.count == 2 else { return nil }
        return hypot(pts[0].x - pts[1].x, pts[0].y - pts[1].y)
    }

    private func averageDisplacementFromStart() -> CGPoint? {
        guard !activeTouches.isEmpty else { return nil }
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        for rec in activeTouches.values {
            dx += rec.lastPoint.x - rec.startPoint.x
            dy += rec.lastPoint.y - rec.startPoint.y
        }
        let c = CGFloat(activeTouches.count)
        return CGPoint(x: dx / c, y: dy / c)
    }

    private func startInertia() {
        stopInertia()
        let link = CADisplayLink(target: self, selector: #selector(stepInertia))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopInertia() {
        displayLink?.invalidate()
        displayLink = nil
        scrollVelocity = .zero
    }

    @objc private func stepInertia() {
        scrollVelocity.x *= 0.90
        scrollVelocity.y *= 0.90

        if abs(scrollVelocity.x) < 0.15 && abs(scrollVelocity.y) < 0.15 {
            stopInertia()
            return
        }

        TransportClient.shared.send(PacketBuilder.scroll(dx: Float(scrollVelocity.x), dy: Float(scrollVelocity.y)))
    }
}
