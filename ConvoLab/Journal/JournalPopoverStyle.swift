import SwiftUI
import UIKit

nonisolated enum JournalPopoverStyle {
    static let editHeader = adaptive(light: 0x398c43, dark: 0x398c43)
    static let editOriginal = adaptive(light: 0xfff7a9, dark: 0xfff7a9)
    static let editReplacement = adaptive(light: 0xfffdf2, dark: 0xfffdf2)
    static let surface = adaptive(light: 0xffffff, dark: 0x2a3338)
    static let ink = adaptive(light: 0x4b1800, dark: 0xe2e9ee)
    static let muted = adaptive(light: 0x65727b, dark: 0xabb8c0)
    static let line = adaptive(light: 0xe5e7e5, dark: 0x455055)
    static let tutorOutline = adaptive(light: 0xb6cde5, dark: 0x597895)
    static let learnerOutline = adaptive(light: 0xadca9e, dark: 0x64885a)
    static let reactionRing = adaptive(light: 0x7499c2, dark: 0x8eb4dc)
    static let accent = adaptive(light: 0x347b9b, dark: 0x80c0dd)
    static let onAccent = adaptive(light: 0xffffff, dark: 0x172d3d)
    static let correctionFill = adaptive(light: 0xfbe9e9, dark: 0x482c31)
    static let correctionLine = adaptive(light: 0xc76870, dark: 0xd28c94)
    static let optionalFill = adaptive(light: 0xfff2c5, dark: 0x443b25)
    static let optionalLine = adaptive(light: 0xcaa33e, dark: 0xcfad55)

    private static func adaptive(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xff) / 255,
                           green: CGFloat((hex >> 8) & 0xff) / 255,
                           blue: CGFloat(hex & 0xff) / 255, alpha: 1)
        }
    }
}

struct JournalSuggestionButtonStyle: ButtonStyle {
    let applied: Bool
    @Environment(\.isEnabled) private var isEnabled
    @ScaledMetric(relativeTo: .subheadline) private var pointSize: CGFloat = 14

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: pointSize, weight: .medium))
            .foregroundStyle(Color(uiColor: applied ? JournalPopoverStyle.ink : JournalPopoverStyle.onAccent))
            .padding(.horizontal, 12).padding(.vertical, 10).frame(minHeight: 44)
            .background(Color(uiColor: applied ? JournalPopoverStyle.surface : JournalPopoverStyle.accent))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(uiColor: applied ? JournalPopoverStyle.line : JournalPopoverStyle.accent)))
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}
