import Foundation

enum FileChange: Sendable {
  case changed(URL)
  case added(URL)
  case deleted(URL)
}

enum FileMonitorError: Error {
  case invalidDirectory(URL)
}

final class FileMonitor {
  private struct FileState: Equatable {
    let modificationDate: Date?
    let fileSize: Int?
  }

  private let directory: URL
  private let pollInterval: DispatchTimeInterval
  private var snapshot: [String: FileState]
  private var continuation: AsyncStream<FileChange>.Continuation?
  private let queue: DispatchQueue
  private var timer: DispatchSourceTimer?

  let stream: AsyncStream<FileChange>

  init(directory: URL, pollInterval: DispatchTimeInterval = .milliseconds(250)) throws {
    guard directory.isFileURL else {
      throw FileMonitorError.invalidDirectory(directory)
    }

    var isDirectory: ObjCBool = false
    guard
      FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw FileMonitorError.invalidDirectory(directory)
    }

    self.directory = directory
    self.pollInterval = pollInterval
    self.snapshot = try Self.snapshot(directory: directory)
    self.queue = DispatchQueue(label: "spmgraph.filemonitor")

    var continuation: AsyncStream<FileChange>.Continuation?
    self.stream = AsyncStream { continuation = $0 }
    self.continuation = continuation
  }

  func start() throws {
    guard timer == nil else {
      return
    }

    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval)
    timer.setEventHandler { [weak self] in
      guard let self else {
        return
      }

      do {
        let currentSnapshot = try Self.snapshot(directory: self.directory)
        Self.emitChanges(from: self.snapshot, to: currentSnapshot, continuation: self.continuation)
        self.snapshot = currentSnapshot
      } catch {
        self.continuation?.finish()
        timer.cancel()
      }
    }

    self.timer = timer
    timer.resume()
  }

  deinit {
    timer?.cancel()
    continuation?.finish()
  }
}

private extension FileMonitor {
  private static func snapshot(directory: URL) throws -> [String: FileState] {
    let contents = try FileManager.default.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [
        .contentModificationDateKey,
        .fileSizeKey,
        .isRegularFileKey
      ],
      options: [.skipsSubdirectoryDescendants]
    )

    var snapshot: [String: FileState] = [:]
    snapshot.reserveCapacity(contents.count)

    for url in contents {
      let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])
      guard values.isRegularFile == true else {
        continue
      }

      snapshot[url.path] = FileState(
        modificationDate: values.contentModificationDate,
        fileSize: values.fileSize
      )
    }

    return snapshot
  }

  private static func emitChanges(
    from previousSnapshot: [String: FileState],
    to currentSnapshot: [String: FileState],
    continuation: AsyncStream<FileChange>.Continuation?
  ) {
    for (path, state) in currentSnapshot {
      if let previousState = previousSnapshot[path] {
        if previousState != state {
          continuation?.yield(.changed(URL(fileURLWithPath: path)))
        }
      } else {
        continuation?.yield(.added(URL(fileURLWithPath: path)))
      }
    }

    for path in previousSnapshot.keys where currentSnapshot[path] == nil {
      continuation?.yield(.deleted(URL(fileURLWithPath: path)))
    }
  }
}
