import MoneyJarCore
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// `@State` is a macro in current SDKs, and its plugin ships only with full Xcode.
/// This names the property wrapper type directly, so the free Command Line Tools are enough to build.
public typealias ViewState = SwiftUI.State

public enum Theme {
    public static let page = adaptive(0xF1F4F2, 0x121817)
    public static let card = adaptive(0xFFFFFF, 0x1C2422)
    public static let line = adaptive(0xDFE6E2, 0x303B38)
    /// Stands in for a hidden amount.
    public static let pill = adaptive(0xDFE6E2, 0x3A4744)
    public static let well = adaptive(0xF1F4F2, 0x28322F)
    public static let sidebar = adaptive(0x0E3B34, 0x0B211D)
    public static let accent = adaptive(0x0E6655, 0x55BFA9)
    public static let accentFill = adaptive(0x0E5A4D, 0x1C7A69)
    public static let left = adaptive(0xC9D3CE, 0x4A5753)
    public static let marigold = Color(hex: 0xEDAE3B)

    // Chart colours, checked for colour-blind separation and contrast on both card colours.
    public static let received = adaptive(0x128C76, 0x25A58C)
    public static let spent = adaptive(0xD4552E, 0xDE6A42)
    public static let saved = adaptive(0x5B63C9, 0x7C86E8)

    public static let principal = adaptive(0x2F7FC1, 0x4A93D4)
    public static let interest = adaptive(0xB9770E, 0xC48A24)

    public static let jarColors: [(name: String, color: Color)] = [
        ("pine", adaptive(0x127A68, 0x38A892)), ("marigold", adaptive(0xE09414, 0xEDAB38)),
        ("brick", adaptive(0xBD4A38, 0xDB6B57)), ("sky", adaptive(0x297DBF, 0x59A6E6)),
        ("plum", adaptive(0x824582, 0xB378B3)), ("moss", adaptive(0x6B852E, 0x99B354)),
    ]

    public static func jar(_ name: String) -> Color { jarColors.first { $0.name == name }?.color ?? jarColors[0].color }

    public static func adaptive(_ light: Int, _ dark: Int) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { NSColor(Color(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)) })
        #else
        Color(uiColor: UIColor { UIColor(Color(hex: $0.userInterfaceStyle == .dark ? dark : light)) })
        #endif
    }

    public static func categoryIcon(_ name: String) -> String {
        let n = name.lowercased()
        let map: [([String], String)] = [
            (["grocer", "vegetable", "kirana"], "cart"), (["cloth", "fashion", "shoe"], "tshirt"), (["rent", "house", "home", "maint"], "house"),
            (["bill", "electric", "recharge", "internet", "phone"], "bolt"), (["travel", "flight", "trip"], "airplane"),
            (["petrol", "fuel", "cab", "car", "transport"], "car"), (["eat", "food", "restaurant", "dining"], "fork.knife"),
            (["health", "medic", "doctor", "pharma"], "cross.case"), (["school", "educ", "book", "course"], "book"),
            (["movie", "entertain", "fun", "subscription"], "play.rectangle"), (["gift"], "gift"), (["emi", "loan", "insur"], "building.columns"),
            (["pet"], "pawprint"), (["kid", "child", "baby"], "figure.and.child.holdinghands"),
        ]
        return map.first { $0.0.contains { n.contains($0) } }?.1 ?? "tag"
    }
}

public extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

public struct JarGlass: Shape {
    public init() {}

    public func path(in r: CGRect) -> Path {
        func p(_ x: Double, _ y: Double) -> CGPoint { .init(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var path = Path()
        path.move(to: p(0.20, 0.12))
        path.addLine(to: p(0.20, 0.17))
        path.addCurve(to: p(0.03, 0.34), control1: p(0.20, 0.24), control2: p(0.03, 0.22))
        path.addLine(to: p(0.03, 0.87))
        path.addQuadCurve(to: p(0.17, 0.99), control: p(0.03, 0.99))
        path.addLine(to: p(0.83, 0.99))
        path.addQuadCurve(to: p(0.97, 0.87), control: p(0.97, 0.99))
        path.addLine(to: p(0.97, 0.34))
        path.addCurve(to: p(0.80, 0.17), control1: p(0.97, 0.22), control2: p(0.80, 0.24))
        path.addLine(to: p(0.80, 0.12))
        path.closeSubpath()
        return path
    }
}

/// The fill level, from the base up to the shoulder of the jar, with a gently curved surface.
public struct JarFill: Shape {
    var level: Double
    public init(level: Double) { self.level = level }
    public var animatableData: Double { get { level } set { level = newValue } }

    public func path(in r: CGRect) -> Path {
        guard level > 0 else { return Path() }
        let top = r.minY + r.height * (0.96 - 0.76 * min(level, 1))
        let wave = r.height * 0.018
        var path = Path()
        path.move(to: .init(x: r.minX, y: top))
        path.addCurve(to: .init(x: r.maxX, y: top),
                      control1: .init(x: r.minX + r.width * 0.35, y: top - wave * 2),
                      control2: .init(x: r.minX + r.width * 0.65, y: top + wave * 2))
        path.addLine(to: .init(x: r.maxX, y: r.maxY))
        path.addLine(to: .init(x: r.minX, y: r.maxY))
        path.closeSubpath()
        return path
    }
}

/// Outline jar that sits alongside the system icons.
public struct JarIcon: View {
    public init() {}

    public var body: some View {
        ZStack(alignment: .top) {
            JarGlass().stroke(style: .init(lineWidth: 1.2, lineJoin: .round)).padding(.top, 1)
            RoundedRectangle(cornerRadius: 1).frame(width: 9.5, height: 2.4)
        }
        .frame(width: 12.5, height: 16)
        .accessibilityHidden(true)
    }
}

public struct JarPicture: View {
    let level: Double
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(level: Double, color: Color) {
        self.level = level
        self.color = color
    }

    public var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                JarGlass().fill(Theme.card.opacity(0.7))
                JarFill(level: level).fill(color).clipShape(JarGlass())
                JarGlass().stroke(color.opacity(0.6), lineWidth: max(1.5, w * 0.02))
                Capsule().fill(.white.opacity(0.32)).frame(width: w * 0.055, height: h * 0.36).offset(x: w * 0.12, y: h * 0.42)
                RoundedRectangle(cornerRadius: h * 0.025).fill(color).frame(width: w * 0.72, height: h * 0.11).offset(x: w * 0.14)
                Rectangle().fill(.black.opacity(0.14)).frame(width: w * 0.72, height: max(1, h * 0.012)).offset(x: w * 0.14, y: h * 0.07)
            }
        }
        .aspectRatio(0.78, contentMode: .fit)
        .animation(reduceMotion ? nil : .spring(duration: 0.6, bounce: 0.15), value: level)
        .accessibilityHidden(true)
    }
}

public extension Accounted {
    /// "counts in February", for a transaction that counts in another month than its date.
    var countsIn: String? { accountingShift == 0 ? nil : "counts in \(accountingMonth().formatted(.dateTime.month(.wide)))" }
}
