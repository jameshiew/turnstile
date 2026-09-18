import Foundation

struct ChromeProfileStore: Sendable {
  private let applicationSupportURL: URL

  init(applicationSupportURL: URL? = nil) {
    self.applicationSupportURL =
      applicationSupportURL
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
      ?? URL.applicationSupportDirectory
  }

  func profiles(for browser: Browser) throws -> [Browser] {
    guard let dataURL = dataDirectory(for: browser) else { return [] }
    let stateURL = dataURL.appending(path: "Local State")
    let data: Data
    do {
      data = try Data(contentsOf: stateURL)
    } catch CocoaError.fileReadNoSuchFile {
      return []
    }
    guard let state = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw ChromeProfileStoreError.invalidLocalState
    }
    guard let profileState = state["profile"] as? [String: Any],
      let cache = profileState["info_cache"] as? [String: Any]
    else { return [] }

    return cache.compactMap { directory, value -> ChromeProfile? in
      guard let attributes = value as? [String: Any],
        attributes["is_omitted"] as? Bool != true,
        attributes["is_ephemeral"] as? Bool != true
      else { return nil }
      let name = (attributes["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let profile = ChromeProfile(
        directory: directory,
        name: name.flatMap { $0.isEmpty ? nil : $0 } ?? directory
      )
      return isAvailable(profile, in: dataURL) ? profile : nil
    }
    .sorted {
      let comparison = $0.name.localizedStandardCompare($1.name)
      return comparison == .orderedSame
        ? $0.directory < $1.directory
        : comparison == .orderedAscending
    }
    .map(browser.withProfile)
  }

  func isAvailable(_ browser: Browser) -> Bool {
    guard let profile = browser.profile else { return true }
    guard let dataURL = dataDirectory(for: browser) else { return false }
    return isAvailable(profile, in: dataURL)
  }

  func dataDirectory(for browser: Browser) -> URL? {
    Self.dataDirectoryPath(for: browser.bundleIdentifier).map {
      applicationSupportURL.appending(path: $0, directoryHint: .isDirectory)
    }
  }

  private func isAvailable(_ profile: ChromeProfile, in dataURL: URL) -> Bool {
    guard profile.isValid else { return false }
    var isDirectory: ObjCBool = false
    return FileManager.default.fileExists(
      atPath: dataURL.appending(path: profile.directory).path,
      isDirectory: &isDirectory
    ) && isDirectory.boolValue
  }

  private static func dataDirectoryPath(for bundleIdentifier: String) -> String? {
    switch bundleIdentifier.lowercased() {
    case "com.google.chrome": "Google/Chrome"
    case "com.google.chrome.beta": "Google/Chrome Beta"
    case "com.google.chrome.dev": "Google/Chrome Dev"
    case "com.google.chrome.canary": "Google/Chrome Canary"
    case "com.google.chrome.for.testing": "Google/Chrome for Testing"
    default: nil
    }
  }
}

enum ChromeProfileStoreError: LocalizedError {
  case invalidLocalState

  var errorDescription: String? {
    switch self {
    case .invalidLocalState:
      "Chrome’s saved profile list is damaged and could not be read."
    }
  }
}
