import ImageIO
import SwiftUI

extension AskUserQuestion {
  /// Every answer has a picture, and no text of its own to show, so they are picked by it: side by side and large, instead of in a list.
  var isAnsweredWithPictures: Bool {
    options.count > 1 && options.allSatisfy { $0.picture != nil && $0.preview == nil }
  }
}

/// How large the pictures of a question are: all as high as each other and each in its own shape, so nothing in them is
/// cut off.
struct PromptInputQuestionPictureRow: Equatable {
  static let spacing: CGFloat = 8
  /// A picture that isn't there yet, or never comes.
  static let unknownRatio: CGFloat = 3 / 4
  private static let ratios: ClosedRange<CGFloat> = 9 / 16...4 / 3
  private static let scrollingHeight: CGFloat = 150

  let height: CGFloat
  let widths: [CGFloat]

  /// Two or three share the room there is. More, or ones that would come out too low, go on past its edge.
  init(ratios: [CGFloat?], room: CGFloat, heights: ClosedRange<CGFloat> = ChatTheme.ComposerTheme().questionPictureHeights) {
    let ratios = ratios.map { ($0 ?? Self.unknownRatio).clamped(to: Self.ratios) }
    let shared = (room - Self.spacing * CGFloat(ratios.count - 1)) / max(ratios.reduce(0, +), .ulpOfOne)
    let height = ratios.count <= 3 && shared >= heights.lowerBound ? min(shared, heights.upperBound) : Self.scrollingHeight.clamped(to: heights)
    self.height = height
    widths = ratios.map { $0 * height }
  }
}

private extension CGFloat {
  func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

/// The answers of a question as large pictures side by side, each with its words under it. Those of a multi-select
/// question are numbered in the order they were picked. Holding one shows all of it.
struct PromptInputQuestionPictures: View {
  let question: AskUserQuestion
  /// The ids of the options picked, in the order they were.
  let picked: [String]
  /// From the edge of the composer, which the row scrolls out to, to its words.
  let inset: CGFloat
  let onSelect: (AskUserQuestion.Option) -> Void
  /// None of the pictures can be shown.
  let onNoPictures: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.chatTheme) private var chatTheme

  /// What there is of each option's picture, by its id. Missing while it loads.
  @State private var pictures: [String: Loaded] = [:]
  @State private var room: CGFloat = 330

  enum Loaded {
    case picture(CGImage)
    case failed

    var image: CGImage? { if case .picture(let image) = self { image } else { nil } }
  }

  var body: some View {
    let row = PromptInputQuestionPictureRow(
      ratios: question.options.map { pictures[$0.id]?.image.map { CGFloat($0.width) / CGFloat($0.height) } },
      room: room, heights: chatTheme.composer.questionPictureHeights
    )
    ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: PromptInputQuestionPictureRow.spacing) {
        ForEach(Array(question.options.enumerated()), id: \.element.id) { index, option in
          PromptInputQuestionPicture(
            option: option,
            picture: pictures[option.id]?.image,
            size: CGSize(width: row.widths[index], height: row.height),
            number: question.multiSelect ? picked.firstIndex(of: option.id).map { $0 + 1 } : nil,
            isPicked: picked.contains(option.id),
            onSelect: { onSelect(option) }
          )
        }
      }
      .frame(minWidth: room)
      // In the row itself: margins of the scroll view were gone once the pictures came in wider than the card.
      .padding(.horizontal, inset)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    .onGeometryChange(for: CGFloat.self) { [inset] in $0.size.width - inset * 2 } action: { room = $0 }
    .task { await load() }
  }

  private func load() async {
    await withTaskGroup(of: (String, CGImage?).self) { group in
      for option in question.options {
        guard let url = option.picture else { continue }
        group.addTask { (option.id, await Self.picture(at: url)) }
      }
      for await (id, picture) in group where Task.isCancelled == false {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { pictures[id] = picture.map(Loaded.picture) ?? .failed }
      }
    }
    if Task.isCancelled == false, question.options.allSatisfy({ pictures[$0.id]?.image == nil }) { onNoPictures() }
  }

  /// As large as the large one needs it, and ready to draw.
  @concurrent
  private nonisolated static func picture(at url: URL) async -> CGImage? {
    guard let data = try? await URLSession.shared.data(from: url).0, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: 1200,
    ] as CFDictionary)
  }
}

private struct PromptInputQuestionPicture: View {
  let option: AskUserQuestion.Option
  let picture: CGImage?
  let size: CGSize
  /// Its place among those picked.
  let number: Int?
  let isPicked: Bool
  let onSelect: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.chatTheme) private var chatTheme
  @Environment(\.openURL) private var openURL

  private static let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

  var body: some View {
    Button(action: onSelect) {
      VStack(spacing: 7) {
        tile
        VStack(spacing: 1) {
          Text(option.label)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
          if let description = option.description, description != option.label {
            Text(description)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .lineLimit(2)
        .multilineTextAlignment(.center)
      }
      .frame(width: size.width)
      .contentShape(.rect)
    }
    .buttonStyle(PromptInputQuestionPictureStyle(reducesMotion: reduceMotion))
    // On the button itself: the menu's own view has it as an element too, and it would be read twice.
    .accessibilityAddTraits(isPicked ? .isSelected : [])
    .accessibilityLabel([option.label, option.pictureLabel, option.description].compactMap { $0 }.joined(separator: ", "))
    .accessibilityValue(number.map { "Number \($0)" } ?? "")
    .accessibilityActions {
      if let link = option.link { Button("Where it’s from") { openURL(link) } }
    }
    // The large picture is the menu's own, with what can be done with it under it.
    .contextMenu {
      Button(isPicked ? "Unpick" : "Pick", systemImage: isPicked ? "minus.circle" : "checkmark.circle", action: onSelect)
        .disabled(isPicked && number == nil)
      if let link = option.link {
        Button("Where it’s from", systemImage: "safari") { openURL(link) }
      }
    } preview: {
      large
    }
  }

  /// The marks over a picture are plain black and white: `primary` and `background` let it through in a glass sheet.
  private var ink: Color { colorScheme == .dark ? .white : .black }
  private var paper: Color { colorScheme == .dark ? .black : .white }

  private var tile: some View {
    Color.primary.opacity(0.06)
      .overlay {
        if let picture {
          Image(decorative: picture, scale: 1).resizable().scaledToFill().transition(.opacity)
        }
      }
      .frame(width: size.width, height: size.height)
      .overlay(alignment: .bottomTrailing) {
        if let badge = option.pictureBadge {
          Text(badge)
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(height: 21)
            .background(.black.opacity(0.55), in: .capsule)
            .padding(7)
            .accessibilityHidden(true)
        }
      }
      .clipShape(Self.shape)
      // The first line is the words' color and the second the composer's, so it is seen on any picture.
      .overlay {
        ZStack {
          Self.shape.inset(by: 2.5).strokeBorder(chatTheme.composer.fill.map(AnyShapeStyle.init) ?? AnyShapeStyle(paper), lineWidth: 2)
          Self.shape.strokeBorder(ink, lineWidth: 2.5)
        }
        .opacity(isPicked ? 1 : 0)
        .animation(.easeOut(duration: 0.08), value: isPicked)
      }
      .overlay(alignment: .topTrailing) {
        if let number {
          Text("\(number)")
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(number)))
            .foregroundStyle(paper)
            .frame(minWidth: 24, minHeight: 24)
            .background(ink, in: .circle)
            .overlay { Circle().strokeBorder(paper, lineWidth: 1.5) }
            .padding(9)
            .accessibilityHidden(true)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
        }
      }
  }

  /// As much of it as there is, uncropped.
  @ViewBuilder
  private var large: some View {
    if let picture {
      Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit)
    } else {
      Color.primary.opacity(0.06).frame(width: 240, height: 320)
    }
  }
}

private struct PromptInputQuestionPictureStyle: ButtonStyle {
  let reducesMotion: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.85 : 1)
      .scaleEffect(configuration.isPressed && !reducesMotion ? 0.97 : 1)
      .animation(.snappy(duration: 0.18), value: configuration.isPressed)
  }
}
