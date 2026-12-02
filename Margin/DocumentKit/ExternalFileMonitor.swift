import Darwin
import Foundation

enum ExternalChangeDecision: Equatable {
  case unchanged
  case reloadFromDisk
  case conflict

  static func decide(lastKnownDisk: String, local: String, disk: String) -> Self {
    if disk == lastKnownDisk || disk == local { return .unchanged }
    if local == lastKnownDisk { return .reloadFromDisk }
    return .conflict
  }
}

@MainActor
final class ExternalFileMonitor: ObservableObject {
  enum State: Equatable {
    case stopped
    case monitoring
    case failed(String)
  }

  @Published private(set) var state: State = .stopped
  private var source: DispatchSourceFileSystemObject?
  private var retryTask: Task<Void, Never>?
  private var monitoredURL: URL?
  private var changeHandler: (() -> Void)?

  func start(url: URL, onChange: @escaping () -> Void) {
    stop()
    monitoredURL = url.standardizedFileURL
    changeHandler = onChange
    installSource(reconnecting: false)
  }

  func stop() {
    source?.cancel()
    source = nil
    retryTask?.cancel()
    retryTask = nil
    monitoredURL = nil
    changeHandler = nil
    state = .stopped
  }

  private func installSource(reconnecting: Bool) {
    guard let monitoredURL else { return }
    let descriptor = Darwin.open(monitoredURL.path, O_EVTONLY)
    guard descriptor >= 0 else {
      let error = errno
      if !reconnecting || error != ENOENT {
        let message = String(cString: strerror(error))
        state = .failed("External change monitoring is unavailable: \(message)")
      }
      scheduleRetry(after: .milliseconds(750))
      return
    }

    retryTask?.cancel()
    retryTask = nil

    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor,
      eventMask: [.write, .delete, .rename, .attrib, .extend],
      queue: DispatchQueue.global(qos: .utility)
    )

    source.setEventHandler { [weak self, weak source] in
      let event = source?.data ?? []
      Task { @MainActor [weak self, weak source] in
        guard let self, let source, self.source === source else { return }
        changeHandler?()

        if event.contains(.delete) || event.contains(.rename) {
          self.source?.cancel()
          self.source = nil
          scheduleRetry(after: .milliseconds(350))
        }
      }
    }
    source.setCancelHandler { Darwin.close(descriptor) }
    self.source = source
    source.resume()
    state = .monitoring
    if reconnecting { changeHandler?() }
  }

  private func scheduleRetry(after delay: Duration) {
    retryTask?.cancel()
    retryTask = Task { [weak self] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled else { return }
      self?.installSource(reconnecting: true)
    }
  }
}
