import Foundation
import Testing

@testable import Turnstile

@MainActor
struct WorkspaceClientTests {
  @Test
  func acceptsAnAppWithoutRegisteredWebSchemes() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let identifier = "test.turnstile.\(UUID().uuidString)"
    let url = try makeApplication(in: root, name: "Reader", identifier: identifier)
    let workspace = SystemWorkspaceClient()

    let browser = try workspace.browser(at: url)

    #expect(browser.bundleIdentifier == identifier)
    #expect(browser.displayName == "Reader")
    #expect(browser.applicationURL == url.standardizedFileURL)
    #expect(workspace.isAvailable(browser))
    #expect(!workspace.supportsProfiles(browser))
  }

  @Test
  func rejectsAnAppWithoutABundleIdentifier() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = try makeApplication(in: root, name: "Broken", identifier: "")

    #expect(throws: WorkspaceClientError.invalidApplication) {
      try SystemWorkspaceClient().browser(at: url)
    }
  }

  @Test
  func rejectsAnotherCopyOfTurnstile() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let identifier = "net.hiew.turnstile"
    let app = try makeApplication(in: root, name: "Turnstile", identifier: identifier)
    let copy = try makeApplication(in: root, name: "Copy", identifier: identifier)
    let workspace = SystemWorkspaceClient(bundle: try #require(Bundle(url: app)))

    #expect(throws: WorkspaceClientError.cannotAddTurnstile) {
      try workspace.browser(at: copy)
    }
  }

  @Test
  func launchesProfileURLsAsArgumentsInANewInstance() throws {
    let supportURL = URL(filePath: "/tmp/Turnstile test support")
    let workspace = SystemWorkspaceClient(
      profileStore: ChromeProfileStore(applicationSupportURL: supportURL)
    )
    let browser = makeBrowser(name: "Chrome", bundleIdentifier: "com.google.Chrome")
      .withProfile(ChromeProfile(directory: "Profile 1", name: "Work"))
    let webURL = try #require(URL(string: "https://example.com/?query=a%20b&next=work#test"))
    let file = URL(filePath: "/tmp/local page #1 %.html")

    let configuration = try #require(
      workspace.openConfiguration(for: browser, urls: [webURL, file]))

    #expect(configuration.createsNewApplicationInstance)
    #expect(configuration.activates)
    #expect(!configuration.addsToRecentItems)
    #expect(
      configuration.arguments == [
        "--user-data-dir=/tmp/Turnstile test support/Google/Chrome",
        "--profile-directory=Profile 1",
        webURL.absoluteString,
        file.absoluteString,
      ])
  }

  @Test
  func reusesTheRunningInstanceForOrdinaryBrowsers() throws {
    let configuration = try #require(
      SystemWorkspaceClient().openConfiguration(
        for: makeBrowser(name: "Chrome", bundleIdentifier: "com.google.Chrome"),
        urls: [URL(filePath: "/tmp/local.html")]
      ))

    #expect(!configuration.createsNewApplicationInstance)
    #expect(configuration.arguments.isEmpty)
  }

  @Test
  func refusesToLaunchAProfileWhoseDataDirectoryIsUnknown() {
    let renamed = makeBrowser(name: "Chrome", bundleIdentifier: "com.google.Chrome.next")
      .withProfile(ChromeProfile(directory: "Profile 1", name: "Work"))

    let configuration = SystemWorkspaceClient().openConfiguration(
      for: renamed,
      urls: [URL(filePath: "/tmp/local.html")]
    )

    #expect(configuration == nil)
  }

  @Test
  func refusesToOpenAMissingProfileBeforeLaunchingChrome() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let applicationURL = try makeApplication(
      in: root, name: "Chrome", identifier: "com.google.Chrome")
    let browser = Browser(
      bundleIdentifier: "com.google.Chrome",
      displayName: "Chrome",
      applicationURL: applicationURL,
      profile: ChromeProfile(directory: "Default", name: "Personal")
    )
    let workspace = SystemWorkspaceClient(
      profileStore: ChromeProfileStore(applicationSupportURL: root)
    )

    #expect(!workspace.isAvailable(browser))
    await #expect(throws: WorkspaceClientError.profileNotFound(browser.destinationName)) {
      try await workspace.open([URL(filePath: "/tmp/test.html")], in: browser)
    }
  }

  @Test
  func acceptsLocalHTMLFilesWhenResolvingTheDestination() async {
    let browser = makeBrowser(
      name: "Missing",
      bundleIdentifier: "test.turnstile.missing.\(UUID().uuidString)"
    )
    let workspace = SystemWorkspaceClient()
    let file = URL(filePath: "/tmp/local page #1 %.html")

    await #expect(throws: WorkspaceClientError.applicationNotFound(browser.destinationName)) {
      try await workspace.open([file], in: browser)
    }
  }

  @Test
  func rejectsUnsupportedSchemesBeforeOpeningABrowser() async throws {
    let workspace = SystemWorkspaceClient()
    let file = URL(filePath: "/tmp/some.html")
    let unsupported = try #require(URL(string: "mailto:someone@example.com"))

    await #expect(throws: WorkspaceClientError.invalidURL) {
      try await workspace.open([file, unsupported], in: makeBrowser(name: "Safari"))
    }
  }

  @Test
  func routesOnlyLocalFilesABrowserIsRegisteredToRender() async {
    let page = URL(filePath: "/tmp/local page #1 %.html")

    #expect(page.isRoutableBrowserURL)
    #expect(URL(filePath: "/tmp/another.htm").isRoutableBrowserURL)
    #expect(!URL(filePath: "/tmp/disk.dmg").isRoutableBrowserURL)
    #expect(!URL(filePath: "/tmp/Documents", directoryHint: .isDirectory).isRoutableBrowserURL)
    #expect(!URL(filePath: "/tmp/notes").isRoutableBrowserURL)

    await #expect(throws: WorkspaceClientError.invalidURL) {
      try await SystemWorkspaceClient().open(
        [page, URL(filePath: "/tmp/disk.dmg")],
        in: makeBrowser(name: "Safari")
      )
    }
  }

  private func makeApplication(in root: URL, name: String, identifier: String) throws -> URL {
    let applicationURL = root.appending(path: "\(name).app", directoryHint: .isDirectory)
    let contents = applicationURL.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let info = [
      "CFBundleIdentifier": identifier,
      "CFBundleName": name,
      "CFBundlePackageType": "APPL",
    ]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
      .write(to: contents.appending(path: "Info.plist"))
    return applicationURL
  }
}
