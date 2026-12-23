import Foundation

/// The receiver acknowledges each complete block. Refill only on acknowledgements.
/// The window bounds queued traffic even if the other Mac stops responding.
final class LiveSpeed {
  private(set) var pending = 0
  private(set) var active = false
  private var discard = 0
  private var since: Double = 0
  private var bytes = 0
  private var average = ThroughputWindow()
  private var lastAck: Double = 0
  private var generation = 0
  var onStall: () -> Void = {}
  static let window = 2

  func begin(send: () -> Void) {
    guard !active else { return }
    active = true
    generation += 1
    since = ProcessInfo.processInfo.systemUptime
    lastAck = since
    bytes = 0
    average = ThroughputWindow()
    discard = pending
    fill(send)
    watchdog(generation, after: 15)
  }

  func end() {
    active = false
    generation += 1
  }

  private func fill(_ send: () -> Void) {
    while active && pending < Self.window {
      pending += 1
      send()
    }
  }

  func acknowledge(send: () -> Void) -> Double? {
    guard pending > 0 else { return nil }
    pending -= 1
    guard active else { return nil }
    lastAck = ProcessInfo.processInfo.systemUptime
    fill(send)
    if discard > 0 {
      discard -= 1
      since = lastAck
      return nil
    }
    bytes += Channel.probeSize
    let elapsed = lastAck - since
    // Coalesce UI changes only. The wire stream does not pause or use a polling timer.
    guard elapsed >= 0.5 else { return nil }
    defer {
      bytes = 0
      since = lastAck
    }
    return average.record(bytes: bytes, duration: elapsed)
  }

  private func watchdog(_ token: Int, after delay: Double) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, active, generation == token else { return }
      let left = 15 - (ProcessInfo.processInfo.systemUptime - lastAck)
      if left > 0 {
        watchdog(token, after: left)
      } else {
        end()
        onStall()
      }
    }
  }
}

/// Measure bytes per elapsed second, including the appropriate fraction
/// of the oldest interval. Slow acknowledgements count for their full duration.
struct ThroughputWindow {
  private var samples: [(duration: Double, bytes: Double)] = []
  mutating func record(bytes: Int, duration: Double) -> Double {
    precondition(duration > 0)
    samples.append((duration, Double(bytes)))
    var remaining = 3.0
    var total = 0.0
    var seconds = 0.0
    for i in samples.indices.reversed() {
      let sample = samples[i]
      let used = min(remaining, sample.duration)
      seconds += used
      total += sample.bytes * (used / sample.duration)
      remaining -= used
      if remaining <= 0 {
        samples.removeFirst(i)
        break
      }
    }
    return total * 8 / seconds / 1e6
  }
}
