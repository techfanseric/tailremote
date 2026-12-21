import Foundation

/// Sends the viewer's aspect ratio to DeskRelay. DeskRelay remains the owner of
/// height bounds, display changes, persistence, and error recovery.
@MainActor
final class DeskRelayViewportSync {
    private struct Viewport: Equatable, Sendable {
        let width: Int
        let height: Int
    }

    private var pending: Task<Void, Never>?
    private var lastSubmitted: Viewport?

    deinit {
        pending?.cancel()
    }

    func submit(width: Double, height: Double) {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return }
        let viewport = Viewport(width: max(1, Int(width.rounded())), height: max(1, Int(height.rounded())))
        guard viewport != lastSubmitted else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                if await Self.apply(viewport) {
                    self?.lastSubmitted = viewport
                }
            } catch {
                // A newer resize superseded this request.
            }
            self?.pending = nil
        }
    }

    private static func apply(_ viewport: Viewport) async -> Bool {
        await Task.detached(priority: .utility) {
            do {
                let root = URL(fileURLWithPath: NSHomeDirectory())
                    .appendingPathComponent("Library/Application Support/FoldPhoneVirtualDisplay", isDirectory: true)
                let statusURL = root.appendingPathComponent("status.json")
                let statusData = try Data(contentsOf: statusURL)
                guard let status = try JSONSerialization.jsonObject(with: statusData) as? [String: Any],
                      status["active"] as? Bool == true,
                      let instance = status["control"] as? String,
                      UUID(uuidString: instance) != nil,
                      let port = CFMessagePortCreateRemote(nil, ("deskrelay.display." + instance) as CFString)
                else { return false }
                let read = try JSONSerialization.data(withJSONObject: ["action": "read"])
                var reply: Unmanaged<CFData>?
                let readCode = CFMessagePortSendRequest(
                    port, 1, read as CFData, 0.5, 1, CFRunLoopMode.defaultMode.rawValue, &reply
                )
                guard readCode == kCFMessagePortSuccess,
                      let controlsData = reply?.takeRetainedValue() as Data?,
                      let controls = try JSONSerialization.jsonObject(with: controlsData) as? [String: Any],
                      controls["portrait"] as? Bool == true,
                      controls["locked"] as? Bool != true,
                      let width = controls["width"] as? NSNumber,
                      width.doubleValue > 0,
                      let heightInfo = controls["portraitHeight"] as? [String: Any],
                      let minimum = (heightInfo["minimum"] as? NSNumber)?.intValue,
                      let maximum = (heightInfo["maximum"] as? NSNumber)?.intValue
                else { return false }

                let rawPercent = Int((Double(viewport.height) / Double(viewport.width) * 100).rounded())
                let percent = min(maximum, max(minimum, rawPercent))
                // DeskRelay's disabled state means its own full-height mode.
                // This avoids asking it for a value beyond its supported range.
                let enabled = rawPercent < maximum
                if let currentEnabled = heightInfo["enabled"] as? NSNumber,
                   let currentPercent = heightInfo["percent"] as? NSNumber,
                   currentEnabled.boolValue == enabled, currentPercent.intValue == percent {
                    return true
                }

                let command: [String: Any] = [
                    "action": "height",
                    "cover": controls["cover"] as? Bool ?? false,
                    "portrait": true,
                    "width": width.intValue,
                    "enabled": enabled,
                    "percent": percent,
                ]
                let request = try JSONSerialization.data(withJSONObject: command)
                var ignoredReply: Unmanaged<CFData>?
                let writeCode = CFMessagePortSendRequest(
                    port, 1, request as CFData, 0.5, 20, CFRunLoopMode.defaultMode.rawValue, &ignoredReply
                )
                if let ignoredReply { _ = ignoredReply.takeRetainedValue() }
                return writeCode == kCFMessagePortSuccess
            } catch {
                // DeskRelay may be stopped or changing displays. Its next state
                // update will make the next viewport report retry naturally.
                return false
            }
        }.value
    }
}
