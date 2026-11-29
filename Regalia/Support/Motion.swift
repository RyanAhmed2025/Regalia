import AppKit
import SwiftUI
import QuartzCore

enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    static var micro: TimeInterval { reduce ? 0.08 : 0.12 }
    static var standard: TimeInterval { reduce ? 0.12 : 0.25 }
    static var panel: TimeInterval { reduce ? 0.15 : 0.40 }
    static var contraction: TimeInterval { reduce ? 0.15 : 0.42 }
    static func spring(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.86)
    }
}
