import AppKit
import VimdowCore

/// Glides windows toward their destinations in step with the display refresh.
@MainActor
final class WindowAnimator: NSObject {
    /// Applies one frame to a window. `previous` is the frame applied before it,
    /// and `isFinal` marks the destination, which must be applied in full.
    typealias Apply = @MainActor (_ id: UUID, _ frame: CGRect, _ previous: CGRect,
                                  _ isFinal: Bool, _ anchor: ResizeAnchor?) throws -> CGRect

    private struct Glide {
        var motion: FrameMotion
        var anchor: ResizeAnchor?
        var completion: @MainActor (Result<CGRect, any Error>) -> Void
    }

    /// Reports a failure after a glide has stopped; the window stays where it was.
    var onFailure: ((UUID, any Error) -> Void)?
    private let apply: Apply
    private var glides: [UUID: Glide] = [:]
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    init(apply: @escaping Apply) {
        self.apply = apply
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Where a gliding window is heading; nil when it is at rest.
    func destination(of id: UUID) -> CGRect? { glides[id]?.motion.target }

    /// The frame most recently applied to a gliding window.
    func presentedFrame(of id: UUID) -> CGRect? { glides[id]?.motion.frame }

    func glide(_ id: UUID, from frame: CGRect, to target: CGRect, anchor: ResizeAnchor?,
               completion: @escaping @MainActor (Result<CGRect, any Error>) -> Void) throws {
        if var glide = glides[id] {
            glide.motion.retarget(target)
            glide.anchor = anchor
            glide.completion = completion
            glides[id] = glide
        } else if frame != target {
            // Held keys repeat about once per smoothing time, so their steps blend together.
            let smoothTime = min(max(NSEvent.keyRepeatInterval, 1.0 / 30), 0.1)
            glides[id] = Glide(motion: FrameMotion(from: frame, to: target, smoothTime: smoothTime),
                               anchor: anchor, completion: completion)
        } else {
            completion(.success(frame))
            return
        }
        // A link can stop firing, for example when its display goes to sleep.
        guard link == nil || CACurrentMediaTime() - lastTimestamp > 0.25 else { return }
        if !startLink(near: frame) { _ = try finish(id) }
    }

    func cancel(_ id: UUID) {
        glides[id] = nil
        if glides.isEmpty { stopLink() }
    }

    func finish(_ id: UUID) throws -> CGRect? {
        guard let glide = glides.removeValue(forKey: id) else { return nil }
        if glides.isEmpty { stopLink() }
        let result = Result { try apply(id, glide.motion.target, glide.motion.frame, true, glide.anchor) }
        glide.completion(result)
        return try result.get()
    }

    /// Finish every window before reporting any errors; presentation may enter a modal run loop.
    func finishAll() -> [(UUID, any Error)] {
        var failures: [(UUID, any Error)] = []
        for id in Array(glides.keys) {
            do { _ = try finish(id) }
            catch WindowFailure.unavailableWindow { continue }
            catch { failures.append((id, error)) }
        }
        return failures
    }

    @objc private func screensChanged() {
        for (id, error) in finishAll() { onFailure?(id, error) }
    }

    private func startLink(near frame: CGRect) -> Bool {
        link?.invalidate()
        link = nil
        let screens = NSScreen.screens
        guard let primary = screens.first else { return false }
        let bounds = screens.map { WindowGeometry.quartzFrame(from: $0.frame, primaryHeight: primary.frame.height) }
        let screen = screens[WindowGeometry.screenIndex(for: frame, screens: bounds) ?? 0]
        let link = screen.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = CACurrentMediaTime()
        return true
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let elapsed = link.targetTimestamp - lastTimestamp
        lastTimestamp = link.targetTimestamp
        var failures: [(UUID, any Error)] = []
        for (id, var glide) in glides {
            let previous = glide.motion.frame
            let frame = glide.motion.advance(by: elapsed)
            let finished = glide.motion.isFinished
            glides[id] = finished ? nil : glide
            guard frame != previous || finished else { continue }
            do {
                let actual = try apply(id, frame, previous, finished, glide.anchor)
                if finished { glide.completion(.success(actual)) }
            } catch {
                glides[id] = nil
                glide.completion(.failure(error))
                failures.append((id, error))
            }
        }
        if glides.isEmpty { stopLink() }
        // Report last: an alert runs a modal loop that can fire this link again.
        for (id, error) in failures { onFailure?(id, error) }
    }
}
