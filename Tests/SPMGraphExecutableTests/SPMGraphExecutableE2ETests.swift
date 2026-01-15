//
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

import Basics
import FixtureSupport
import Foundation
import Testing

@Suite(.serialized)
struct SPMGraphExecutableE2ETests {
  // auto reset to its initial value before it test runs
  private let process = Process()
  private let outputPipe = Pipe()
  private let errorPipe = Pipe()

  @Test(
    arguments: [
      "",
      "visualize ",
      "tests ",
      "config ",
      "load ",
      "lint ",
    ]
  )
  func help(command: String) throws {
    let trimmed = command.trimmingCharacters(in: .whitespaces)
    let arguments = trimmed.isEmpty ? ["--help"] : [trimmed, "--help"]
    try runToolProcess(arguments: arguments)
    assertProcess()
  }

  @Test()
  func visualize() async throws {
    // GIVEN
    let outputPath = try localFileSystem.tempDirectory
      .appending(component: "graph")
      .appending(extension: "png")

    // WHEN
    try runToolProcess(arguments: [
      "visualize",
      AbsolutePath.fixturePackagePath.pathString,
      "-o",
      outputPath.pathString
    ])

    // THEN
    assertProcess()

    #expect(localFileSystem.exists(outputPath))

    // Cleanup
    try localFileSystem.removeFileTree(outputPath)
  }

  @Test(arguments: ["textDump", "textFile"])
  func tests(outputMode: String) throws {
    // GIVEN
    let changedFilePath = AbsolutePath.fixturePackagePath
      .appending(component: "Sources")
      .appending(component: "BaseModule")
      .appending(component: "BaseModule")
      .appending(extension: "swift")

    // WHEN
    try runToolProcess(arguments: [
      "tests",
      AbsolutePath.fixturePackagePath.pathString,
      "--files",
      changedFilePath.pathString,
      "--output",
      outputMode,
      "--verbose"
    ])

    // THEN
    assertProcess(
      // Depending on the context the stderr can have errors about duplicate symbols, to be reviewed!
      expectsError: nil,
      outputContains: outputMode == "textDump"
      ? "ModuleWithUnusedDepTests,BaseModuleTests"
      : "saved the formatted list of test modules to"
    )

    if outputMode == "textFile" {
      let outputPath = try #require(localFileSystem.currentWorkingDirectory)
        .appending(component: "output")
        .appending(extension: "txt")
      #expect(localFileSystem.exists(outputPath))
      try localFileSystem.removeFileTree(outputPath)
    }
  }

  @Test func initialConfig() async throws {
    // WHEN
    try runToolProcess(
      arguments: [
        "config",
        AbsolutePath.fixturePackagePath.pathString,
        "-d",
        AbsolutePath.buildDir.pathString,
        "--verbose"
      ],
      waitForExit: false
    )

    // THEN

    // Await for the package to be created and loaded
    try await Task.sleep(for: .seconds(4))

    #expect(
      localFileSystem.exists(.configPackagePath),
      "It creates the config package in the buildDir"
    )
    let configContents = try localFileSystem.getDirectoryContents(.configPackagePath)
    #expect(configContents.contains("Package.swift"))
    #expect(configContents.contains("Sources"))
    #expect(
      localFileSystem.exists(.userConfigFilePath),
      "It creates a spmgraph config file in the same dir as the Package"
    )

    process.terminate()
    assertProcess()

    // The config package outlives the process
    #expect(localFileSystem.exists(.configPackagePath))

    // Cleanup
    try localFileSystem.removeFileTree(.userConfigFilePath)
    try localFileSystem.removeFileTree(.dirtyConfigFilePath)
    try localFileSystem.removeFileTree(.configPackagePath)
  }

  @Test func configWhenEditing() async throws {
    // GIVEN
    createUserConfigFile()
    try stubUserConfigFile()

    // WHEN
    let buildDir = try localFileSystem.tempDirectory
      .appending(component: "buildDir")
    try runToolProcess(
      arguments: [
        "config",
        AbsolutePath.fixturePackagePath.pathString,
        "-d",
        buildDir.pathString
      ],
      waitForExit: false
    )

    // THEN

    // Await for the package to be created and loaded
    try await Task.sleep(for: .seconds(2))

    // It creates the config package in the buildDir
    #expect(localFileSystem.exists(.configPackagePath))
    let configContents = try localFileSystem.getDirectoryContents(.configPackagePath)
    #expect(configContents.contains("Package.swift"))
    #expect(configContents.contains("Sources"))
    #expect(
      try localFileSystem.getDirectoryContents(.configPackageSources) ==
      [
        "SPMGraphConfig.swift"
      ]
    )
    #expect(
      try localFileSystem.readFileContents(.configPackageConfigFile) ==
      .userConfigStub,
      "The config package config file has the same content as the user config file"
    )

    // WHEN - the user config file is updated

    let updatedConfigContent = """
      import Foundation
      import PackageModel
      import SPMGraphDescriptionInterface
      
      let spmGraphConfig = SPMGraphConfig(
        lint: SPMGraphConfig.Lint(isStrict: true)
      )
      """
    try stubUserConfigFile(with: updatedConfigContent)

    // Ensure the file is updated
    try await Task.sleep(for: .seconds(1))

    // THEN
    #expect(
      try localFileSystem.readFileContents(.userConfigFilePath) ==
      updatedConfigContent,
      "The user spmgraph config file should be updated reflecting the changes done"
    )

    process.terminate()
    assertProcess()

    // The config package outlives the process
    #expect(localFileSystem.exists(.configPackagePath))

    // Cleanup
    try localFileSystem.removeFileTree(.userConfigFilePath)
    try localFileSystem.removeFileTree(.dirtyConfigFilePath)
  }

  /// Tests the `load functionality`, which feeds the user configuration into spmgraph, by building it and dynamically loading it's dylib.
  ///
  /// - warning: It depends on the serial execution of the tests and on the config package being loaded into memory beforehand.
  ///
  /// - note: This could be improved to rely on two separate `Process`s to run both `config` and `load` in sequence,
  /// instead of relying on the serial order of tests.
  @Test(.disabled("Disabled while spmgraph is not open source and can't be easily resolved as a package"))
  func testLoad() async throws {
    createUserConfigFile()
    try stubUserConfigFile()

    // Ensure the file is updated
    try await Task.sleep(for: .seconds(1))

    let buildDir = try localFileSystem.tempDirectory
      .appending(component: "buildDir")

    try runToolProcess(
      arguments: [
        "load",
        AbsolutePath.fixturePackagePath.pathString,
        "-d",
        buildDir.pathString
      ],
      waitForExit: true
    )
    assertProcess()
  }

  /// Tests the `lint functionality`, which depends on the the user config being loaded into spmgraph.
  ///
  /// - warning: It depends on the serial execution of the tests and on the user config dylib being generated.
  ///
  /// - note: This could be improved to rely on two separate `Process`s to run `config`, `load` and `lint` in sequence,
  /// instead of relying on the serial order of tests.
  @Test(.disabled("Disabled due to issue with duplicate symbols"))
  func testLint() async throws {
    let outputPath = "lint_output"

    try runToolProcess(
      arguments: [
        "lint",
        AbsolutePath.fixturePackagePath.pathString,
        "--strict",
        "-o",
        outputPath,
        "-d",
        AbsolutePath.buildDir.pathString,
        "--verbose"
      ],
      waitForExit: true
    )

    let outputAbsolutePath = try #require(localFileSystem.currentWorkingDirectory)
      .appending(component: "lint_output")
      .appending(extension: "txt")
    #expect(localFileSystem.exists(outputAbsolutePath))
    try localFileSystem.removeFileTree(outputAbsolutePath)
  }
}

// MARK: - Helpers

private extension SPMGraphExecutableE2ETests {
  func runToolProcess(
    arguments: [String],
    waitForExit: Bool = true
  ) throws {
    let executableURL = Bundle.productsDirectory.appendingPathComponent("spmgraph")

    process.executableURL = executableURL
    process.arguments = arguments
    process.standardOutput = outputPipe
    process.standardError = errorPipe

    try process.run()
    if waitForExit {
      process.waitUntilExit()
    }
  }

  func assertProcess(
    expectsError: Bool? = false,
    outputContains: String? = nil,
    _ sourceLocation: SourceLocation = #_sourceLocation
  ) {
    let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
    let outputContent = String(data: outputData, encoding: .utf8) ?? ""
    let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
    let errorContent = String(data: errorData, encoding: .utf8) ?? ""

    if let expectsError {
      #expect(
        errorContent.isEmpty != expectsError,
        expectsError
        ? "Expected error, but none was found."
        : "Unexpected error found: \(errorContent)",
        sourceLocation: sourceLocation
      )
    }

    if let outputContains {
      #expect(
        outputContent.contains(outputContains),
        sourceLocation: sourceLocation
      )
    }
  }

  func createUserConfigFile() {
    localFileSystem.createEmptyFiles(
      at: .fixturePackagePath,
      files: "SPMGraphConfig.swift"
    )
  }

  func stubUserConfigFile(with content: String = .userConfigStub) throws {
    try localFileSystem.writeFileContents(
      .userConfigFilePath,
      string: content
    )

    if !localFileSystem.exists(.userConfigFilePath) {
      Issue.record("Missing SPMGraphConfig.swift fixture file")
    }
  }
}

private extension ProcessInfo {
  static var isSpmgraphTestPlan: Bool {
    processInfo.environment["TESTPLAN"] == "spmgraph"
  }
}

private extension Bundle {
  /// Returns path to the built products directory.
  static var productsDirectory: URL {
    #if os(macOS)
    if ProcessInfo.isSpmgraphTestPlan {
      for bundle in allBundles where bundle.bundlePath.hasSuffix(".xctest") {
        return bundle.bundleURL.deletingLastPathComponent()
      }
      fatalError("couldn't find the products directory")
    } else {
      return localFileSystem.currentWorkingDirectory!
        .appending(".build")
        .appending(component: "debug")
        .asURL
    }
    #else
    return main.bundleURL
    #endif
  }
}

private extension AbsolutePath {
  static var buildDir: AbsolutePath {
    do {
      return try localFileSystem.tempDirectory
        .appending(component: "buildDir")
    } catch {
      Issue.record("Unable to resolve custom build directory path")
      preconditionFailure("Unable to resolve custom build directory path")
    }
  }

  static let configPackagePath: AbsolutePath = buildDir.appending(component: "spmgraph-config")
  static let configPackageSources = configPackagePath
    .appending("Sources")
    .appending("SPMGraphConfig")
  static let configPackageConfigFile = configPackagePath
    .appending("Sources")
    .appending("SPMGraphConfig")
    .appending("SPMGraphConfig.swift")

  static let userConfigFilePath: AbsolutePath = fixturePackagePath
    .appending(component: "SPMGraphConfig.swift")
  static let dirtyConfigFilePath: AbsolutePath = fixturePackagePath
    .appending(component: "PMGraphConfig.swift")
}

private extension String {
  static let userConfigStub: String = """
    import Foundation
    import PackageModel
    import SPMGraphDescriptionInterface
    
    let spmGraphConfig = SPMGraphConfig.default
    """
}
