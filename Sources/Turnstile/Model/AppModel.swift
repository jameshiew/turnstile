import AppKit
import Observation

@MainActor
@Observable
final class BrowserLibrary {
  private(set) var browsers: [Browser]
  let loadErrorMessage: String?

  @ObservationIgnored private let repository: any BrowserRepository

  init(repository: any BrowserRepository) {
    self.repository = repository

    do {
      browsers = try BrowserCollection(repository.load()).elements
      loadErrorMessage = nil
    } catch {
      browsers = []
      loadErrorMessage = error.localizedDescription
    }
  }

  func add(_ browser: Browser) throws {
    try update { try $0.add(browser) }
  }

  func add(_ browsers: [Browser]) throws {
    try update { collection in
      for browser in browsers {
        try collection.add(browser)
      }
    }
  }

  func remove(id: Browser.ID) throws {
    try update { $0.remove(id: id) }
  }

  func move(id: Browser.ID, direction: BrowserCollection.MoveDirection) throws {
    try update { $0.move(id: id, direction: direction) }
  }

  func move(fromOffsets source: IndexSet, toOffset destination: Int) throws {
    try update { $0.move(fromOffsets: source, toOffset: destination) }
  }

  func canMove(id: Browser.ID, direction: BrowserCollection.MoveDirection) -> Bool {
    guard let collection = try? BrowserCollection(browsers) else { return false }
    return collection.canMove(id: id, direction: direction)
  }

  private func update(_ mutation: (inout BrowserCollection) throws -> Void) throws {
    var updated = try BrowserCollection(browsers)
    try mutation(&updated)
    try repository.save(updated.elements)
    browsers = updated.elements
  }
}

@MainActor
@Observable
final class AppModel {
  let browsers: BrowserLibrary
  let settings: ApplicationSettings

  private(set) var pendingURLs: [URL] = []
  private(set) var preferredPickerPlacement: PickerPlacement?
  private(set) var isAddingBrowser = false
  private(set) var browserAddition: BrowserAddition?
  private(set) var browserAdditionError: String?
  private(set) var isRouting = false
  private(set) var isSettingDefaultBrowser = false
  private(set) var isDefaultBrowser: Bool
  private(set) var presentedError: PresentedError?

  @ObservationIgnored private let workspace: any WorkspaceClient

  init(
    repository: any BrowserRepository,
    workspace: any WorkspaceClient,
    settings: ApplicationSettings = ApplicationSettings()
  ) {
    let browsers = BrowserLibrary(repository: repository)
    self.browsers = browsers
    self.workspace = workspace
    self.settings = settings
    isDefaultBrowser = workspace.isDefaultBrowser()

    if let message = browsers.loadErrorMessage {
      presentedError = PresentedError(
        title: "Browser List Could Not Be Loaded",
        message: message
      )
    }
  }

  var hasPendingURLs: Bool {
    !pendingURLs.isEmpty
  }

  /// Resolves availability once per pass so the picker's highlight, keyboard
  /// shortcuts and per-row state cannot disagree with each other.
  var destinations: [Destination] {
    var assignedShortcuts = 0
    return browsers.browsers.map { browser in
      let isAvailable = isAvailable(browser)
      var shortcut: Int?
      if isAvailable, assignedShortcuts < Destination.shortcutLimit {
        assignedShortcuts += 1
        shortcut = assignedShortcuts
      }
      return Destination(browser: browser, isAvailable: isAvailable, shortcut: shortcut)
    }
  }

  func receive(_ urls: [URL], preferredPickerPlacement: PickerPlacement? = nil) {
    let routableURLs = urls.filter(\.isRoutableBrowserURL)
    guard !routableURLs.isEmpty else { return }

    pendingURLs.append(contentsOf: routableURLs)
    self.preferredPickerPlacement = preferredPickerPlacement
  }

  func addBrowser(presentation: BrowserAddition.Presentation = .settings) async {
    guard !isAddingBrowser, browserAddition == nil else { return }
    isAddingBrowser = true
    defer { isAddingBrowser = false }

    guard let applicationURL = await workspace.chooseBrowser() else { return }

    do {
      let browser = try workspace.browser(at: applicationURL)
      if workspace.supportsProfiles(browser) {
        var profiles: [Browser] = []
        var message: String?
        do {
          profiles = try await workspace.profiles(for: browser)
          if profiles.isEmpty {
            message =
              "No profiles found. Open \(browser.displayName) and create a profile, then add it here."
          }
        } catch {
          message = "Profiles could not be loaded. \(error.localizedDescription)"
        }
        browserAdditionError = nil
        browserAddition = BrowserAddition(
          browser: browser, profiles: profiles, message: message, presentation: presentation
        )
      } else {
        try browsers.add(browser)
      }
    } catch {
      present(error, title: "Browser Could Not Be Added")
    }
  }

  func addSelectedBrowsers(ids: Set<Browser.ID>) {
    guard let browserAddition else { return }
    let selected = browserAddition.choices.filter { ids.contains($0.id) }
    guard !selected.isEmpty else { return }
    do {
      try browsers.add(selected)
      dismissBrowserAddition()
    } catch {
      browserAdditionError = error.localizedDescription
    }
  }

  func dismissBrowserAddition() {
    browserAddition = nil
    browserAdditionError = nil
  }

  func removeBrowser(id: Browser.ID) {
    do {
      try browsers.remove(id: id)
    } catch {
      present(error, title: "Browser Could Not Be Removed")
    }
  }

  func moveBrowser(
    id: Browser.ID,
    direction: BrowserCollection.MoveDirection
  ) {
    do {
      try browsers.move(id: id, direction: direction)
    } catch {
      present(error, title: "Browser Order Could Not Be Saved")
    }
  }

  func moveBrowsers(fromOffsets source: IndexSet, toOffset destination: Int) {
    do {
      try browsers.move(fromOffsets: source, toOffset: destination)
    } catch {
      present(error, title: "Browser Order Could Not Be Saved")
    }
  }

  func routePendingURLs(to browser: Browser) async -> Bool {
    guard !isRouting, !pendingURLs.isEmpty else { return false }

    let urls = pendingURLs
    isRouting = true
    defer { isRouting = false }

    do {
      try await workspace.open(urls, in: browser)
      pendingURLs.removeFirst(min(urls.count, pendingURLs.count))
      if pendingURLs.isEmpty {
        preferredPickerPlacement = nil
      }
      return true
    } catch {
      present(error, title: "Link Could Not Be Opened")
      return false
    }
  }

  func cancelRouting() {
    guard !isRouting else { return }
    pendingURLs.removeAll()
    preferredPickerPlacement = nil
  }

  func setAsDefaultBrowser() async {
    guard !isSettingDefaultBrowser else { return }
    guard !browsers.browsers.isEmpty else {
      presentedError = PresentedError(
        title: "Add a Browser First",
        message: "Turnstile needs at least one destination browser before it becomes the default."
      )
      return
    }

    isSettingDefaultBrowser = true
    defer { isSettingDefaultBrowser = false }

    do {
      try await workspace.makeDefaultBrowser()
      refreshDefaultBrowserStatus()
    } catch {
      refreshDefaultBrowserStatus()
      if !isDefaultBrowser {
        present(error, title: "Default Browser Could Not Be Changed")
      }
    }
  }

  func refreshDefaultBrowserStatus() {
    isDefaultBrowser = workspace.isDefaultBrowser()
  }

  func icon(for browser: Browser) -> NSImage {
    workspace.icon(for: browser)
  }

  func isAvailable(_ browser: Browser) -> Bool {
    workspace.isAvailable(browser)
  }

  func dismissError() {
    presentedError = nil
  }

  private func present(_ error: any Error, title: String) {
    presentedError = PresentedError(title: title, message: error.localizedDescription)
  }
}

struct PickerPlacement: Equatable {
  let anchor: NSPoint
  let visibleScreenFrame: NSRect
}

struct PresentedError: Identifiable, Equatable {
  let id = UUID()
  let title: String
  let message: String
}

struct BrowserAddition: Identifiable {
  enum Presentation {
    case settings
    case picker
  }

  let id = UUID()
  let browser: Browser
  let profiles: [Browser]
  let message: String?
  let presentation: Presentation

  var choices: [Browser] { [browser] + profiles }
}

struct Destination: Identifiable {
  static let shortcutLimit = 9

  let browser: Browser
  let isAvailable: Bool
  let shortcut: Int?

  var id: Browser.ID { browser.id }
}
