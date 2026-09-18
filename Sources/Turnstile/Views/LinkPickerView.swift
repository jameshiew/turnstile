import AppKit
import SwiftUI

struct LinkPickerView: View {
  @Bindable var model: AppModel
  @State private var hoveredBrowserID: Browser.ID?

  var body: some View {
    let destinations = model.destinations
    let preferred = destinations.first(where: \.isAvailable)

    return VStack(spacing: 0) {
      if destinations.isEmpty {
        emptyState
      } else {
        browserChoices(destinations, preferredID: preferred?.id)
      }

      keyboardHint(preferred?.browser)
        .padding(.top, 5)

      Divider()
        .padding(.vertical, 8)

      linkSummary
    }
    .padding(PickerWindowPresentation.contentPadding)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .stroke(.separator.opacity(0.7), lineWidth: 0.5)
    }
    .padding(PickerWindowPresentation.outerPadding)
    .browserAdditionSheet(model: model, presentation: .picker)
    .onKeyPress(.return) {
      guard let preferred, !model.isRouting else { return .ignored }
      route(to: preferred.browser)
      return .handled
    }
  }

  private var linkSummary: some View {
    HStack(spacing: 10) {
      Image(systemName: "link")
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.tint)
        .frame(width: 30, height: 30)
        .background(.tint.opacity(0.12), in: Circle())

      VStack(alignment: .leading, spacing: 1) {
        HStack(spacing: 6) {
          Text(title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)

          if model.pendingURLs.count > 1 {
            Text("\(model.pendingURLs.count)")
              .font(.caption2.monospacedDigit().weight(.medium))
              .foregroundStyle(.secondary)
              .padding(.horizontal, 5)
              .padding(.vertical, 1)
              .background(.quaternary, in: Capsule())
          }
        }

        Text(model.pendingURLs.first?.absoluteString ?? "")
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
          .truncationMode(.middle)
      }

      Spacer(minLength: 4)

      Button {
        cancel()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 10, weight: .semibold))
          .frame(width: 24, height: 24)
          .background(.quaternary, in: Circle())
      }
      .buttonStyle(.plain)
      .keyboardShortcut(.cancelAction)
      .help("Cancel")
      .disabled(model.isRouting)
    }
  }

  private func browserChoices(
    _ destinations: [Destination],
    preferredID: Browser.ID?
  ) -> some View {
    ScrollView(.horizontal) {
      LazyHStack(spacing: PickerWindowPresentation.browserChoiceSpacing) {
        ForEach(destinations) { destination in
          let browser = destination.browser

          Button {
            route(to: browser)
          } label: {
            BrowserChoice(
              browser: browser,
              icon: model.icon(for: browser),
              shortcut: destination.shortcut,
              isAvailable: destination.isAvailable,
              isHighlighted: hoveredBrowserID == browser.id
                || (hoveredBrowserID == nil && browser.id == preferredID)
            )
          }
          .buttonStyle(.plain)
          .focusEffectDisabled()
          .disabled(model.isRouting || !destination.isAvailable)
          .modifier(NumberShortcut(shortcut: destination.shortcut))
          .onHover { isHovering in
            hoveredBrowserID = isHovering ? browser.id : nil
          }
          .accessibilityLabel("Open in \(browser.destinationName)")
          .help(browser.destinationName + (browser.profile.map { " (\($0.directory))" } ?? ""))
        }
      }
      .frame(minWidth: minimumChoiceRowWidth)
    }
    .scrollIndicators(.hidden)
    .frame(height: PickerWindowPresentation.browserChoiceHeight)
    .padding(.top, PickerWindowPresentation.browserChoicesTopPadding)
    .overlay {
      if model.isRouting {
        ProgressView()
          .controlSize(.small)
          .padding(10)
          .background(.regularMaterial, in: Circle())
      }
    }
  }

  private var emptyState: some View {
    HStack(spacing: 10) {
      Image(systemName: "globe")
        .font(.title3)
        .foregroundStyle(.secondary)

      Text("Add a browser before routing this link.")
        .font(.caption)
        .foregroundStyle(.secondary)

      Spacer()

      Button("Add Browser…") {
        Task { await model.addBrowser(presentation: .picker) }
      }
      .controlSize(.small)
      .disabled(model.isAddingBrowser)
    }
    .frame(
      height: PickerWindowPresentation.browserChoiceHeight
        + PickerWindowPresentation.browserChoicesTopPadding
    )
  }

  private func keyboardHint(_ preferred: Browser?) -> some View {
    Group {
      if let preferred {
        Text("Return: \(preferred.destinationName)  •  Numbers: choose  •  Esc: close")
      } else {
        Text("Esc: close")
      }
    }
    .font(.caption2)
    .foregroundStyle(.tertiary)
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .frame(maxWidth: .infinity, alignment: .center)
  }

  private var minimumChoiceRowWidth: CGFloat {
    PickerWindowPresentation.size(browserCount: model.browsers.browsers.count).width
      - 2 * PickerWindowPresentation.panelContentInset
  }

  private var title: String {
    guard let url = model.pendingURLs.first else { return "Open Link" }
    if url.isFileURL { return url.lastPathComponent }
    return url.host ?? "Open Link"
  }

  private func route(to browser: Browser) {
    Task {
      let didOpen = await model.routePendingURLs(to: browser)
      if didOpen, !model.hasPendingURLs {
        hidePicker()
      }
    }
  }

  private func cancel() {
    model.cancelRouting()
    hidePicker()
  }

  private func hidePicker() {
    NSApplication.shared.windows
      .first(where: { $0.identifier == PickerWindowPresentation.pickerWindowIdentifier })?
      .orderOut(nil)
  }
}

private struct BrowserChoice: View {
  let browser: Browser
  let icon: NSImage
  let shortcut: Int?
  let isAvailable: Bool
  let isHighlighted: Bool

  var body: some View {
    VStack(spacing: 5) {
      Image(nsImage: icon)
        .resizable()
        .scaledToFit()
        .frame(
          width: PickerWindowPresentation.browserIconSize,
          height: PickerWindowPresentation.browserIconSize
        )
        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)

      Text(browser.profile?.name ?? browser.displayName)
        .font(.caption)
        .lineLimit(1)
        .truncationMode(.tail)
    }
    .frame(
      width: PickerWindowPresentation.browserChoiceWidth,
      height: PickerWindowPresentation.browserChoiceHeight,
      alignment: .top
    )
    .background(
      isHighlighted ? Color.accentColor.opacity(0.1) : Color.clear,
      in: RoundedRectangle(cornerRadius: 14, style: .continuous)
    )
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(
          isHighlighted ? Color.accentColor.opacity(0.5) : Color.clear,
          lineWidth: 1
        )
    }
    .overlay(alignment: .topTrailing) {
      if let shortcut {
        Text("\(shortcut)")
          .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
          .foregroundStyle(.primary)
          .frame(
            width: PickerWindowPresentation.shortcutBadgeSize,
            height: PickerWindowPresentation.shortcutBadgeSize
          )
          .background(
            .regularMaterial,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
          )
          .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
              .stroke(.separator.opacity(0.65), lineWidth: 0.5)
          }
          .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
          .padding(PickerWindowPresentation.shortcutBadgeInset)
      }
    }
    .opacity(isAvailable ? 1 : 0.45)
    .overlay(alignment: .topLeading) {
      if !isAvailable {
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.caption2)
          .foregroundStyle(.orange)
          .padding(5)
      }
    }
  }
}

private struct NumberShortcut: ViewModifier {
  let shortcut: Int?

  func body(content: Content) -> some View {
    if let shortcut {
      content.keyboardShortcut(
        KeyEquivalent(Character(String(shortcut))),
        modifiers: []
      )
    } else {
      content
    }
  }
}
