import SwiftUI

/// Renders one display equation (G8) — the phone's own answer to the
/// desktop's KaTeX: a subset renderer for the constructs that show up in
/// chat (LaTeXModel parses them). Fractions stack over a rule, roots get a
/// radical with an overline, super/subscripts that have no Unicode character
/// ride a baseline offset; everything else is painted as its Unicode.
///
/// The expression scrolls sideways rather than wrapping — display math in a
/// chat column stays one line, the way the desktop's block equations do.
struct LaTeXDisplayView: View {
    let expression: String
    var font: Font = Typo.body
    var color: Color = Palette.textPrimary

    var body: some View {
        let elements = LaTeXMath.parseElements(expression)
        ScrollView(.horizontal, showsIndicators: false) {
            row(elements)
                .font(font)
                .foregroundStyle(color)
                .padding(.vertical, 2)
        }
        .accessibilityLabel(expression)
    }

    @ViewBuilder
    private func row(_ elements: [LaTeXMath.LaTeXElement]) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(elements.enumerated()), id: \.offset) { _, element in
                elementView(element)
            }
        }
    }

    /// AnyView breaks the row↔element recursion the way recursive trees do;
    /// the erased views are cheap here (one equation, few elements).
    private func elementView(_ element: LaTeXMath.LaTeXElement) -> AnyView {
        switch element {
        case .text(let run):
            return AnyView(Text(run))
        case .symbol(let symbol):
            return AnyView(Text(symbol))
        case .fraction(let numerator, let denominator):
            return AnyView(
                VStack(spacing: 2) {
                    row(numerator)
                    Rectangle()
                        .fill(color)
                        .frame(height: 1)
                    row(denominator)
                }
            )
        case .sqrt(let root):
            return AnyView(
                HStack(alignment: .top, spacing: 0) {
                    Text("√")
                    VStack(spacing: 1) {
                        Rectangle()
                            .fill(color)
                            .frame(height: 1)
                        row(root)
                    }
                }
            )
        case .superscript(let base, let exponent):
            return AnyView(
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    row(base)
                    row(exponent)
                        .baselineOffset(5)
                }
            )
        case .subscripted(let base, let exponent):
            return AnyView(
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    row(base)
                    row(exponent)
                        .baselineOffset(-5)
                }
            )
        }
    }
}
