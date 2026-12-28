import SwiftUI

/// A slider with its value written beside it.
struct ValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    let text: String
    var width: CGFloat = 80
    var ends: (low: String, high: String)?

    var body: some View {
        LabeledContent(title) {
            HStack {
                if let ends { Text(ends.low).font(.caption) }
                Group {
                    if let step { Slider(value: $value, in: range, step: step) { Text(title) } } else { Slider(value: $value, in: range) { Text(title) } }
                }.labelsHidden().accessibilityValue(text)
                if let ends { Text(ends.high).font(.caption) }
                Text(text).monospacedDigit().frame(width: width, alignment: .trailing).accessibilityHidden(true)
            }
        }
    }
}

enum ValueText {
    /// `0.29` and `9.68` give "29% · +9.7 dB".
    static func sound(_ position: Double, decibels: Double?) -> String {
        let percent = "\(Int((position * 100).rounded()))%"
        guard let decibels else { return percent }
        let tenths = (decibels * 10).rounded() / 10
        let number = String(format: "%.1f", abs(tenths))
        return "\(percent) · \(tenths > 0 ? "+" : tenths < 0 ? "−" : "")\(number) dB"
    }
    /// How long a key or button stays lit in the reactive effect.
    static func reactive(_ speed: Double) -> String { String(format: "%.1f s", speed * 0.5) }
}
