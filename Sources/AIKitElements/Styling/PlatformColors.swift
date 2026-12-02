import SwiftUI

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

extension Color {
  static var platformBackground: Color {
    #if os(macOS)
    Color(nsColor: .windowBackgroundColor)
    #elseif canImport(UIKit)
    Color(uiColor: .systemBackground)
    #else
    Color(white: 1.0)
    #endif
  }

  /// Creates an adaptive color that dynamically resolves for light and dark appearances.
  static func dynamic(light: Color, dark: Color) -> Color {
    #if canImport(UIKit)
    Color(uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
    })
    #elseif canImport(AppKit)
    Color(nsColor: NSColor(name: nil) { appearance in
      let match = appearance.bestMatch(from: [.darkAqua, .aqua])
      return match == .darkAqua ? NSColor(dark) : NSColor(light)
    })
    #else
    light
    #endif
  }

  static var aikitCodeSurface: Color {
    .dynamic(
      light: Color(red: 0.965, green: 0.969, blue: 0.976),
      dark: Color(red: 0.114, green: 0.118, blue: 0.133)
    )
  }

  static var aikitCodeHeaderSurface: Color {
    .dynamic(
      light: Color(red: 0.937, green: 0.945, blue: 0.957),
      dark: Color(red: 0.145, green: 0.149, blue: 0.169)
    )
  }

  static var aikitCodeBorder: Color {
    .dynamic(
      light: Color.black.opacity(0.08),
      dark: Color.white.opacity(0.11)
    )
  }

  static var aikitCodeErrorSurface: Color {
    .dynamic(
      light: Color.red.opacity(0.055),
      dark: Color.red.opacity(0.11)
    )
  }

  static var aikitCodeErrorBorder: Color {
    .dynamic(
      light: Color.red.opacity(0.22),
      dark: Color.red.opacity(0.32)
    )
  }

  static var aikitInlineCodeBackground: Color {
    .dynamic(
      light: Color.black.opacity(0.065),
      dark: Color.white.opacity(0.12)
    )
  }

  static var aikitTableBorder: Color {
    .dynamic(
      light: Color.black.opacity(0.10),
      dark: Color.white.opacity(0.13)
    )
  }

  static var aikitTableHeaderBackground: Color {
    .dynamic(
      light: Color.black.opacity(0.025),
      dark: Color.white.opacity(0.04)
    )
  }

  static var aikitBlockquoteBar: Color {
    .dynamic(
      light: Color.black.opacity(0.22),
      dark: Color.white.opacity(0.26)
    )
  }

  static var aikitDiffAddedBackground: Color {
    .dynamic(
      light: Color.green.opacity(0.11),
      dark: Color.green.opacity(0.16)
    )
  }

  static var aikitDiffAddedForeground: Color {
    .dynamic(
      light: Color(red: 0.08, green: 0.45, blue: 0.18),
      dark: Color(red: 0.49, green: 0.87, blue: 0.56)
    )
  }

  static var aikitDiffRemovedBackground: Color {
    .dynamic(
      light: Color.red.opacity(0.10),
      dark: Color.red.opacity(0.17)
    )
  }

  static var aikitDiffRemovedForeground: Color {
    .dynamic(
      light: Color(red: 0.68, green: 0.13, blue: 0.16),
      dark: Color(red: 0.98, green: 0.52, blue: 0.52)
    )
  }

  static var aikitDiffHunkForeground: Color {
    .dynamic(
      light: Color(red: 0.09, green: 0.42, blue: 0.72),
      dark: Color(red: 0.48, green: 0.75, blue: 0.98)
    )
  }
}
