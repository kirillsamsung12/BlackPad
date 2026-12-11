import UIKit

final class TouchpadSurfaceView: UIView {
    var onToggleKeyboard: (() -> Void)?

    private enum TwoFingerMode {
        case undecided
        case scroll
        case pinch
    }

    private struct TouchRecord {
        let startPoint: CGPoint
        var lastPoint: CGPoint
        let startTime: CFTimeInterval
    }

    private var activeTouches: [ObjectIdentifier: TouchRecord] = [:]
    private var ignoredTouches: Set<ObjectIdentifier> = []
    private var maxFingerCountInSession = 0
    private var sessionMovedTooFar = false
    private var gestureTriggeredInSession = false
    private var wasMultiFingerSession = false
    private var pointerActivated = false

    // Position-space isotropic 1-Euro filter state for 1-finger cursor
    private var filteredPos = CGPoint.zero
    private var lastSampleTime: CFTimeInterval = 0
    private var smoothedSpeed: CGFloat = 0

    private var lastTapEndTime: CFTimeInterval = 0
    private var isDragging = false

    private var twoFingerMode: TwoFingerMode = .undecided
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
            ignoredTouches.removeAll()
            maxFingerCountInSession = 0
            sessionMovedTooFar = false
            gestureTriggeredInSession = false
            wasMultiFingerSession = false
            pointerActivated = false
            twoFingerMode = .undecided
            initialPinchDistance = nil
            smoothedSpeed = 0

            if touches.count == 1, let first = touches.first, !isPalmOrEdgeTouch(first, isSecondary: false) {
                if (now - lastTapEndTime) < 0.25 {
                    isDragging = true
                    TransportClient.shared.sendReliable(PacketBuilder.mouseButton(.left, action: .down))
                }
            }
        }

        for touch in touches {
            let key = ObjectIdentifier(touch)
            let isSecondary = !activeTouches.isEmpty
            if isPalmOrEdgeTouch(touch, isSecondary: isSecondary) {
                ignoredTouches.insert(key)
                continue
            }

            let pt = touch.preciseLocation(in: self)
            activeTouches[key] = TouchRecord(startPoint: pt, lastPoint: pt, startTime: now)

            if activeTouches.count == 1 {
                filteredPos = pt
                lastSampleTime = touch.timestamp
            }
        }

        maxFingerCountInSession = max(maxFingerCountInSession, activeTouches.count)
        if activeTouches.count >= 2 {
            wasMultiFingerSession = true
        }

        if activeTouches.count == 2 {
            twoFingerMode = .undecided
            initialPinchDistance = twoFingerDistance()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let count = activeTouches.count
        guard count > 0 else { return }

        if count == 1 && !wasMultiFingerSession, let touch = touches.first {
            let key = ObjectIdentifier(touch)
            guard !ignoredTouches.contains(key), var record = activeTouches[key] else { return }

            let samples = event?.coalescedTouches(for: touch) ?? [touch]
            var sendDx: CGFloat = 0
            var sendDy: CGFloat = 0

            for sample in samples {
                let rawPos = sample.preciseLocation(in: self)
                let rawDx = rawPos.x - record.lastPoint.x
                let rawDy = rawPos.y - record.lastPoint.y
                record.lastPoint = rawPos

                let dt: CGFloat
                if sample.timestamp > lastSampleTime {
                    dt = CGFloat(min(max(sample.timestamp - lastSampleTime, 0.004), 0.05))
                } else {
                    dt = 1.0 / 120.0
                }
                lastSampleTime = sample.timestamp

                let instSpeed = hypot(rawDx, rawDy) / dt
                smoothedSpeed = smoothedSpeed * 0.65 + instSpeed * 0.35

                // Isotropic 1-Euro filter in position space (identical alpha for X and Y preserves exact 360° angle)
                let cutoff = 18.0 + 0.35 * smoothedSpeed
                let tau = 1.0 / (2.0 * .pi * cutoff)
                let alpha = 1.0 / (1.0 + tau / dt)

                let nextX = filteredPos.x + alpha * (rawPos.x - filteredPos.x)
                let nextY = filteredPos.y + alpha * (rawPos.y - filteredPos.y)
                let fdx = nextX - filteredPos.x
                let fdy = nextY - filteredPos.y
                filteredPos = CGPoint(x: nextX, y: nextY)

                if !pointerActivated {
                    if hypot(rawPos.x - record.startPoint.x, rawPos.y - record.startPoint.y) < 1.5 {
                        continue
                    }
                    pointerActivated = true
                }

                let gain = pointerGain(forSpeed: smoothedSpeed) * CGFloat(TransportClient.shared.cursorSpeed)
                sendDx += fdx * gain
                sendDy += fdy * gain
            }

            if hypot(record.lastPoint.x - record.startPoint.x, record.lastPoint.y - record.startPoint.y) > 10 {
                sessionMovedTooFar = true
            }
            activeTouches[key] = record

            if pointerActivated && (abs(sendDx) > 0.001 || abs(sendDy) > 0.001) {
                TransportClient.shared.send(PacketBuilder.mouseMove(dx: Float(sendDx), dy: Float(sendDy)))
            }
            return
        }

        if count == 1 && wasMultiFingerSession {
            for touch in touches {
                let key = ObjectIdentifier(touch)
                if var rec = activeTouches[key] {
                    rec.lastPoint = touch.preciseLocation(in: self)
                    activeTouches[key] = rec
                }
            }
            return
        }

        var sumDx: CGFloat = 0
        var sumDy: CGFloat = 0
        var movedCount = 0
        var deltas: [CGPoint] = []

        for touch in touches {
            let key = ObjectIdentifier(touch)
            guard !ignoredTouches.contains(key), var record = activeTouches[key] else { continue }
            let pt = touch.preciseLocation(in: self)
            let dx = pt.x - record.lastPoint.x
            let dy = pt.y - record.lastPoint.y
            sumDx += dx
            sumDy += dy
            deltas.append(CGPoint(x: dx, y: dy))
            record.lastPoint = pt
            activeTouches[key] = record
            movedCount += 1

            let driftThreshold: CGFloat = count == 2 ? 14 : 24
            if hypot(pt.x - record.startPoint.x, pt.y - record.startPoint.y) > driftThreshold {
                sessionMovedTooFar = true
            }
        }

        guard movedCount > 0 else { return }
        var avgDx = sumDx / CGFloat(movedCount)
        var avgDy = sumDy / CGFloat(movedCount)

        if count == 2 {
            if twoFingerMode == .undecided {
                if let startDist = initialPinchDistance, let currentDist = twoFingerDistance() {
                    let distDelta = abs(currentDist - startDist)
                    let opposing = deltas.count == 2 && (deltas[0].x * deltas[1].x + deltas[0].y * deltas[1].y) < -0.5
                    if opposing && distDelta > 14 {
                        twoFingerMode = .pinch
                    } else if hypot(avgDx, avgDy) > 3.5 {
                        twoFingerMode = .scroll
                    }
                }
            }

            if twoFingerMode == .pinch {
                if let startDist = initialPinchDistance, let currentDist = twoFingerDistance() {
                    let distDelta = currentDist - startDist
                    if abs(distDelta) > 4 {
                        initialPinchDistance = currentDist
                        TransportClient.shared.send(PacketBuilder.pinchZoom(delta: Float(distDelta * 0.045)))
                    }
                }
                return
            }

            if twoFingerMode == .scroll || twoFingerMode == .undecided {
                // Soft axis stabilization for straight scrolls while keeping full diagonal freedom
                if abs(avgDy) > 2.8 * abs(avgDx) {
                    avgDx *= 0.15
                } else if abs(avgDx) > 2.8 * abs(avgDy) {
                    avgDy *= 0.15
                }

                let sign: CGFloat = TransportClient.shared.naturalScroll ? 1.0 : -1.0
                let s = CGFloat(TransportClient.shared.scrollSpeed) * sign
                let vx = avgDx * s
                let vy = avgDy * s
                scrollVelocity = CGPoint(
                    x: scrollVelocity.x * 0.55 + vx * 0.45,
                    y: scrollVelocity.y * 0.55 + vy * 0.45
                )
                TransportClient.shared.send(PacketBuilder.scroll(dx: Float(vx), dy: Float(vy)))
            }
        } else if (count == 3 || count == 4), !gestureTriggeredInSession {
            if let avgDisp = averageDisplacementFromStart() {
                let threshold: CGFloat = 44
                if abs(avgDisp.x) > threshold || abs(avgDisp.y) > threshold {
                    gestureTriggeredInSession = true
                    haptic.impactOccurred()

                    if count == 3 {
                        if abs(avgDisp.y) >= abs(avgDisp.x) {
                            let id: PacketBuilder.GestureID = avgDisp.y < 0 ? .swipeUp3 : .swipeDown3
                            TransportClient.shared.sendReliable(PacketBuilder.gesture(id))
                        } else {
                            let id: PacketBuilder.GestureID = avgDisp.x < 0 ? .swipeLeft3 : .swipeRight3
                            TransportClient.shared.sendReliable(PacketBuilder.gesture(id))
                        }
                    } else if count == 4 && abs(avgDisp.x) > abs(avgDisp.y) {
                        let id: PacketBuilder.GestureID = avgDisp.x < 0 ? .swipeLeft4 : .swipeRight4
                        TransportClient.shared.sendReliable(PacketBuilder.gesture(id))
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
            let key = ObjectIdentifier(touch)
            ignoredTouches.remove(key)
            if let rec = activeTouches.removeValue(forKey: key) {
                minStartTime = min(minStartTime, rec.startTime)
            }
        }

        if activeTouches.isEmpty {
            if isDragging {
                isDragging = false
                TransportClient.shared.sendReliable(PacketBuilder.mouseButton(.left, action: .up))
                return
            }

            if !cancelled && !sessionMovedTooFar && !gestureTriggeredInSession && (now - minStartTime) < 0.28 {
                switch maxFingerCountInSession {
                case 1:
                    lastTapEndTime = now
                    TransportClient.shared.sendReliable(PacketBuilder.mouseButton(.left, action: .click))
                case 2:
                    TransportClient.shared.sendReliable(PacketBuilder.mouseButton(.right, action: .click))
                case 3:
                    TransportClient.shared.sendReliable(PacketBuilder.gesture(.tap3))
                case 4:
                    haptic.impactOccurred()
                    onToggleKeyboard?()
                default:
                    break
                }
            } else if maxFingerCountInSession == 2 && twoFingerMode == .scroll &&
                        (abs(scrollVelocity.x) > 1.0 || abs(scrollVelocity.y) > 1.0) {
                startInertia()
            }
        }
    }

    private func isPalmOrEdgeTouch(_ touch: UITouch, isSecondary: Bool) -> Bool {
        if touch.majorRadius > 36 {
            return true
        }
        if isSecondary {
            let pt = touch.preciseLocation(in: self)
            if pt.x < 10 || pt.x > bounds.width - 10 {
                return true
            }
        }
        return false
    }

    private func pointerGain(forSpeed speed: CGFloat) -> CGFloat {
        if speed < 45 {
            return 0.65
        } else if speed < 350 {
            let t = (speed - 45) / (350 - 45)
            let smooth = t * t * (3 - 2 * t)
            return 0.65 + (1.85 - 0.65) * smooth
        } else {
            let extra = min((speed - 350) / 850, 1.0)
            return 1.85 + 1.75 * sqrt(extra)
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
        scrollVelocity.x *= 0.92
        scrollVelocity.y *= 0.92

        if abs(scrollVelocity.x) < 0.12 && abs(scrollVelocity.y) < 0.12 {
            stopInertia()
            return
        }

        TransportClient.shared.send(PacketBuilder.scroll(dx: Float(scrollVelocity.x), dy: Float(scrollVelocity.y)))
    }
}
