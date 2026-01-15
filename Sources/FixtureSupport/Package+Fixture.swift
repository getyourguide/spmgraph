//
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
import Foundation
import PackageModel
import Testing
public extension AbsolutePath {
  static var fixturePackagePath: AbsolutePath {
    do {
      return try AbsolutePath(
        validating: "../Resources/PackageFixture",
        relativeTo: .init(validating: #filePath)
      )
    } catch {
      Issue.record("Unable to resolve fixture package path")
      preconditionFailure("Unable to resolve fixture package path")
    }
  }
}

public func loadFixturePackage() async throws -> Package {
  let packagePath = AbsolutePath.fixturePackagePath
  let manifestPath = packagePath.appending(component: Manifest.filename)
  let manifest = Manifest(
    displayName: "LintFixturePackage",
    packageIdentity: .plain("LintFixturePackage"),
    path: manifestPath,
    packageKind: .root(packagePath),
    packageLocation: packagePath.pathString,
    defaultLocalization: nil,
    platforms: [],
    version: nil,
    revision: nil,
    toolsVersion: .v6_0,
    pkgConfig: nil,
    providers: nil,
    cLanguageStandard: nil,
    cxxLanguageStandard: nil,
    swiftLanguageVersions: nil,
    dependencies: [],
    products: [],
    targets: [],
    traits: []
  )

  let modules = try makeFixtureModules(at: packagePath)

  return Package(
    identity: manifest.packageIdentity,
    manifest: manifest,
    path: packagePath,
    targets: modules,
    products: [],
    targetSearchPath: packagePath.appending(component: "Sources"),
    testTargetSearchPath: packagePath.appending(component: "Tests")
  )
}

private func makeFixtureModules(at packagePath: AbsolutePath) throws -> [Module] {
  let baseModule = try makeSwiftModule(
    name: "BaseModule",
    path: packagePath.appending(components: "Sources", "BaseModule"),
    type: .library,
    dependencies: []
  )

  let interfaceModule = try makeSwiftModule(
    name: "InterfaceModule",
    path: packagePath.appending(components: "Sources", "InterfaceModule"),
    type: .library,
    dependencies: [
      .module(baseModule, conditions: [])
    ]
  )

  let networkingLiveModule = try makeSwiftModule(
    name: "NetworkingLive",
    path: packagePath.appending(components: "Sources", "NetworkingLive"),
    type: .library,
    dependencies: [
      .module(interfaceModule, conditions: [])
    ]
  )

  let featureModule = try makeSwiftModule(
    name: "FeatureModule",
    path: packagePath.appending(components: "Sources", "FeatureModule"),
    type: .library,
    dependencies: [
      .module(interfaceModule, conditions: []),
      .module(networkingLiveModule, conditions: [])
    ]
  )

  let storageLiveModule = try makeSwiftModule(
    name: "StorageLive",
    path: packagePath.appending(components: "Sources", "StorageLive"),
    type: .library,
    dependencies: [
      .module(networkingLiveModule, conditions: [])
    ]
  )

  let moduleWithUnusedDep = try makeSwiftModule(
    name: "ModuleWithUnusedDep",
    path: packagePath.appending(components: "Sources", "ModuleWithUnusedDep"),
    type: .library,
    dependencies: [
      .module(baseModule, conditions: []),
      .module(interfaceModule, conditions: [])
    ]
  )

  let baseModuleTests = try makeSwiftModule(
    name: "BaseModuleTests",
    path: packagePath.appending(components: "Tests", "BaseModuleTests"),
    type: .test,
    dependencies: [
      .module(baseModule, conditions: [])
    ]
  )

  let moduleWithUnusedDepTests = try makeSwiftModule(
    name: "ModuleWithUnusedDepTests",
    path: packagePath.appending(components: "Tests", "ModuleWithUnusedDepTests"),
    type: .test,
    dependencies: [
      .module(moduleWithUnusedDep, conditions: [])
    ]
  )

  return [
    baseModule,
    interfaceModule,
    featureModule,
    networkingLiveModule,
    storageLiveModule,
    moduleWithUnusedDep,
    baseModuleTests,
    moduleWithUnusedDepTests
  ]
}

private func makeSwiftModule(
  name: String,
  path: AbsolutePath,
  type: Module.Kind,
  dependencies: [Module.Dependency]
) throws -> SwiftModule {
  let sources = Sources(
    paths: swiftSourceFiles(in: path),
    root: path
  )
  return SwiftModule(
    name: name,
    type: type,
    path: path,
    sources: sources,
    dependencies: dependencies,
    packageAccess: false,
    usesUnsafeFlags: false,
    implicit: false
  )
}

private func swiftSourceFiles(in path: AbsolutePath) -> [AbsolutePath] {
  guard let enumerator = FileManager.default.enumerator(at: path.asURL, includingPropertiesForKeys: nil) else {
    return []
  }

  var files: [AbsolutePath] = []
  while let url = enumerator.nextObject() as? URL {
    guard url.pathExtension == "swift" else { continue }
    if let filePath = try? AbsolutePath(validating: url.path) {
      files.append(filePath)
    }
  }

  return files
}
