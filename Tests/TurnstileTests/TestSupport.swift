import AppKit
import Foundation

@testable import Turnstile

func makeBrowser(
  name: String,
  bundleIdentifier: String? = nil
) -> Browser {
  Browser(
    bundleIdentifier: bundleIdentifier ?? "test.\(name.lowercased())",
    displayName: name,
    applicationURL: URL(filePath: "/Applications/\(name).app")
  )
}

enum TestFailure: Error {
  case expected
}

@MainActor
final class InMemoryBrowserRepository: BrowserRepository {
  var storedBrowsers: [Browser]
  var loadError: (any Error)?
  var saveError: (any Error)?

  init(browsers: [Browser] = []) {
    storedBrowsers = browsers
  }

  func load() throws -> [Browser] {
    if let loadError {
      throw loadError
    }
    return storedBrowsers
  }

  func save(_ browsers: [Browser]) throws {
    if let saveError {
      throw saveError
    }
    storedBrowsers = browsers
  }
}

@MainActor
final class WorkspaceClientSpy: WorkspaceClient {
  var chosenApplicationURL: URL?
  var inspectedBrowser = makeBrowser(name: "Selected")
  var discoveredProfiles: [Browser] = []
  var profileError: (any Error)?
  var openedURLs: [URL] = []
  var openedBrowser: Browser?
  var openError: (any Error)?
  var defaultBrowser = false
  var makeDefaultError: (any Error)?
  var becomesDefaultBeforeMakeDefaultError = false
  var availableBrowserIDs = Set<Browser.ID>()

  func chooseBrowser() async -> URL? {
    chosenApplicationURL
  }

  func browser(at applicationURL: URL) throws -> Browser {
    inspectedBrowser
  }

  func supportsProfiles(_ browser: Browser) -> Bool {
    browser.bundleIdentifier.lowercased().hasPrefix("com.google.chrome")
  }

  func profiles(for browser: Browser) async throws -> [Browser] {
    if let profileError { throw profileError }
    return discoveredProfiles
  }

  func icon(for browser: Browser) -> NSImage {
    NSImage(size: NSSize(width: 32, height: 32))
  }

  func isAvailable(_ browser: Browser) -> Bool {
    availableBrowserIDs.isEmpty || availableBrowserIDs.contains(browser.id)
  }

  func open(_ urls: [URL], in browser: Browser) async throws {
    if let openError {
      throw openError
    }
    openedURLs = urls
    openedBrowser = browser
  }

  func makeDefaultBrowser() async throws {
    if let makeDefaultError {
      defaultBrowser = becomesDefaultBeforeMakeDefaultError
      throw makeDefaultError
    }
    defaultBrowser = true
  }

  func isDefaultBrowser() -> Bool {
    defaultBrowser
  }
}
