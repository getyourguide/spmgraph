//
//  Copyright (c) 2025 GetYourGuide GmbH
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//    http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//
//

import Foundation
import Testing

@testable import SPMGraphConfigSetup

@Suite(.serialized)
struct FileMonitorTests {
  @Test("Emits added events when files appear")
  func testEmitsAddedEvent() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let monitor = try FileMonitor(directory: directory)
    let stream = monitor.stream
    let collector = EventCollector()
    let eventTask = Task {
      for await event in stream {
        await collector.append(event)
      }
    }
    defer { eventTask.cancel() }

    try monitor.start()

    let fileURL = directory.appendingPathComponent("added.txt")
    try Data("hello".utf8).write(to: fileURL)

    let event = try await collector.next(timeout: .seconds(2))
    switch event {
    case .added(let url):
      #expect(normalizedPath(url) == normalizedPath(fileURL))
    default:
      #expect(Bool(false), "Expected an added event")
    }
  }

  @Test("Emits changed events when files are updated")
  func testEmitsChangedEvent() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let fileURL = directory.appendingPathComponent("changed.txt")
    try Data("first".utf8).write(to: fileURL)

    let monitor = try FileMonitor(directory: directory)
    let stream = monitor.stream
    let collector = EventCollector()
    let eventTask = Task {
      for await event in stream {
        await collector.append(event)
      }
    }
    defer { eventTask.cancel() }

    try monitor.start()
    try await Task.sleep(for: .milliseconds(50))

    try Data("second value".utf8).write(to: fileURL)

    let event = try await collector.next(timeout: .seconds(2))
    switch event {
    case .changed(let url):
      #expect(normalizedPath(url) == normalizedPath(fileURL))
    default:
      #expect(Bool(false), "Expected a changed event")
    }
  }

  @Test("Emits deleted events when files are removed")
  func testEmitsDeletedEvent() async throws {
    let directory = try makeTemporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    let fileURL = directory.appendingPathComponent("deleted.txt")
    try Data("bye".utf8).write(to: fileURL)

    let monitor = try FileMonitor(directory: directory)
    let stream = monitor.stream
    let collector = EventCollector()
    let eventTask = Task {
      for await event in stream {
        await collector.append(event)
      }
    }
    defer { eventTask.cancel() }

    try monitor.start()
    try await Task.sleep(for: .milliseconds(50))

    try FileManager.default.removeItem(at: fileURL)

    let event = try await collector.next(timeout: .seconds(2))
    switch event {
    case .deleted(let url):
      #expect(normalizedPath(url) == normalizedPath(fileURL))
    default:
      #expect(Bool(false), "Expected a deleted event")
    }
  }

  @Test("Throws when initialized with invalid directory")
  func testThrowsForInvalidDirectory() {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)

    #expect(throws: FileMonitorError.self) {
      _ = try FileMonitor(directory: directory)
    }
  }
}

private actor EventCollector {
  private var events: [FileChange] = []

  func append(_ event: FileChange) {
    events.append(event)
  }

  func next(timeout: Duration) async throws -> FileChange {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)

    while clock.now < deadline {
      if !events.isEmpty {
        return events.removeFirst()
      }

      try await Task.sleep(for: .milliseconds(20))
    }

    throw TimeoutError()
  }
}

private struct TimeoutError: Error {}

private func makeTemporaryDirectory() throws -> URL {
  let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(
    at: directory,
    withIntermediateDirectories: true,
    attributes: nil
  )
  return directory
}

private func normalizedPath(_ url: URL) -> String {
  let resolvedParent = url.deletingLastPathComponent().resolvingSymlinksInPath()
  return resolvedParent
    .appendingPathComponent(url.lastPathComponent)
    .standardizedFileURL.path
}
