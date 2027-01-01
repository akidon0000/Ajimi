import AXSimCore
import SwiftUI

// コントロールセンターに出す名前、アイコン、説明。

extension AccessibilitySetting {
    var title: LocalizedStringKey {
        switch self {
        case .voiceOver: "VoiceOver"
        case .boldText: "Bold Text"
        case .buttonShapes: "Show Borders"
        case .onOffLabels: "On/Off Labels"
        case .increaseContrast: "Contrast"
        case .reduceTransparency: "Reduce Transparency"
        case .reduceMotion: "Reduce Motion"
        case .smartInvert: "Smart Invert"
        case .classicInvert: "Classic Invert"
        case .grayscale: "Grayscale"
        case .differentiateWithoutColor: "Without Color"
        case .reduceWhitePoint: "White Point"
        }
    }

    var symbol: String {
        switch self {
        case .voiceOver: "accessibility"
        case .boldText: "bold"
        case .buttonShapes: "rectangle.dashed"
        case .onOffLabels: "switch.2"
        case .increaseContrast: "circle.lefthalf.filled"
        case .reduceTransparency: "square.on.square.dashed"
        case .reduceMotion: "circle.dotted.circle"
        case .smartInvert: "circle.righthalf.filled.inverse"
        case .classicInvert: "circle.lefthalf.striped.horizontal.inverse"
        case .grayscale: "circle.dotted.and.circle"
        case .differentiateWithoutColor: "square.on.circle"
        case .reduceWhitePoint: "sun.min"
        }
    }

    var help: LocalizedStringKey {
        switch self {
        case .voiceOver: "Turn the real VoiceOver in the simulator on or off"
        case .boldText: "Bold Text: check that text and icons stay readable in bold"
        case .buttonShapes: "Show Borders: draw a border around buttons that are only text, so they look like buttons"
        case .onOffLabels: "On/Off Labels: show I and O marks on switches"
        case .increaseContrast: "Increase Contrast: system colors and separators get stronger"
        case .reduceTransparency: "Reduce Transparency: blurred and translucent backgrounds become solid"
        case .reduceMotion: "Reduce Motion: check that animations are replaced or removed"
        case .smartInvert: "Smart Invert: invert colors except images and media"
        case .classicInvert: "Classic Invert: invert every color on the screen"
        case .grayscale: "Grayscale: check that information does not depend on color"
        case .differentiateWithoutColor: "Differentiate Without Color: apps should add shapes or text where they use color alone"
        case .reduceWhitePoint: "Reduce White Point: lower the intensity of bright colors"
        }
    }
}

extension VoiceOverGesture {
    var title: LocalizedStringKey {
        switch self {
        case .previous: "Previous"
        case .next: "Next"
        case .activate: "Activate"
        case .escape: "Back"
        case .rotorPrevious: "Rotor ←"
        case .rotorNext: "Rotor →"
        case .rotorUp: "Rotor Up"
        case .rotorDown: "Rotor Down"
        case .pause: "Pause"
        case .magicTap: "Magic Tap"
        case .readAll: "Read All"
        case .readFromHere: "Read from Here"
        }
    }

    var symbol: String {
        switch self {
        case .previous: "chevron.left"
        case .next: "chevron.right"
        case .activate: "hand.tap"
        case .escape: "arrow.uturn.backward"
        case .rotorPrevious: "arrow.counterclockwise"
        case .rotorNext: "arrow.clockwise"
        case .rotorUp: "chevron.up"
        case .rotorDown: "chevron.down"
        case .pause: "pause"
        case .magicTap: "wand.and.stars"
        case .readAll: "text.line.first.and.arrowtriangle.forward"
        case .readFromHere: "text.line.last.and.arrowtriangle.forward"
        }
    }

    /// 指で何をするのと同じか。
    var fingerDescription: LocalizedStringKey {
        switch self {
        case .previous: "Flick left with one finger"
        case .next: "Flick right with one finger"
        case .activate: "Double-tap with one finger"
        case .escape: "Scrub back and forth with two fingers"
        case .rotorPrevious: "Rotate two fingers to the left"
        case .rotorNext: "Rotate two fingers to the right"
        case .rotorUp: "Flick up with one finger"
        case .rotorDown: "Flick down with one finger"
        case .pause: "Tap with two fingers"
        case .magicTap: "Double-tap with two fingers"
        case .readAll: "Swipe up with two fingers"
        case .readFromHere: "Swipe down with two fingers"
        }
    }
}
