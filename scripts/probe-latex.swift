// Parse and approximate the phone's math subset with its own model.
//
// G8: the desktop paints LaTeX through KaTeX; the phone has its own parser
// (Features/Chat/LaTeXModel.swift). This probe compiles that file on the host
// and checks the paths that matter:
//
//   - parseElements + flattenString: display equations become element trees
//     (fractions, roots, scripts, symbols) that read back as their paint.
//   - transformInline / inlineApproximation: the inline path — currency,
//     code spans and escaped dollars stay literal.
//   - displayBlock: which paragraphs are display equations.
//
//     swiftc -o probe scripts/probe-latex.swift \\
//         HermesIOS/Features/Chat/LaTeXModel.swift
//     ./probe

import Foundation

@main
struct LaTeXProbe {
    static func main() {
        var failures = 0
        func check(_ name: String, _ got: String, _ want: String) {
            if got == want {
                print("ok   \(name) -> \(got)")
            } else {
                print("FAIL \(name): got \(got), want \(want)")
                failures += 1
            }
        }
        func checkNil(_ name: String, _ got: String?, _ want: String?) {
            if got == want {
                print("ok   \(name)")
            } else {
                print("FAIL \(name): got \(got ?? "nil"), want \(want ?? "nil")")
                failures += 1
            }
        }
        func flat(_ expression: String) -> String {
            LaTeXMath.flattenString(LaTeXMath.parseElements(expression))
        }

        // 1. Display parsing: structures and symbols.
        check("frac", flat("\\frac{a}{b}"), "(a)/(b)")
        check("sup merged", flat("x^2"), "x²")
        check("sub merged", flat("x_i"), "xᵢ")
        check("greek", flat("\\alpha=\\beta"), "α=β")
        check("sqrt", flat("\\sqrt{x^2+1}"), "√(x²+1)")
        check("e=mc2", flat("E = mc^2"), "E = mc²")
        check("sub script", flat("a_{i+1}"), "aᵢ₊₁")
        check("text", flat("x \\text{hi} y"), "x hi y")
        check("structural sup", flat("x^{\\frac{1}{2}}"), "x^((1)/(2))")
        check("left/right skipped", flat("\\left(x\\right)"), "(x)")

        // 2. Garbage must not crash the parser.
        _ = LaTeXMath.parseElements("}}}^^__\\frac")
        _ = LaTeXMath.parseElements("")
        print("ok   garbage tolerated")

        // 3. The inline path: math in a sentence becomes its approximation;
        //    currency, code spans and escaped dollars stay literal.
        check("inline sup", LaTeXMath.transformInline("The value $x^2$ grows"),
              "The value x² grows")
        check("currency literal", LaTeXMath.transformInline("cost $5 and $6 stay"),
              "cost $5 and $6 stay")
        check("code span literal", LaTeXMath.transformInline("keep `$x^2` literal"),
              "keep `$x^2` literal")
        check("escaped literal", LaTeXMath.transformInline("escaped \\$5\\$ ok"),
              "escaped \\$5\\$ ok")
        check("inline frac", LaTeXMath.inlineApproximation("\\frac{1}{2} + \\sqrt{x}"),
              "(1)/(2) + √(x)")
        check("inline symbols", LaTeXMath.inlineApproximation("\\alpha \\neq \\beta"),
              "α ≠ β")
        check("inline fallback", LaTeXMath.inlineApproximation("e^{i\\pi}"),
              "e^(iπ)")

        // 4. Display detection: a paragraph that is one expression.
        checkNil("block $$", LaTeXMath.displayBlock(from: "$$x^2$$"), "x^2")
        checkNil("block $", LaTeXMath.displayBlock(from: "$x$"), "x")
        checkNil("currency not block", LaTeXMath.displayBlock(from: "cost $5"), nil)
        checkNil("mixed not block", LaTeXMath.displayBlock(from: "a $x$ b"), nil)
        checkNil("empty not block", LaTeXMath.displayBlock(from: "$$$$"), nil)

        print("failures:", failures)
        exit(failures == 0 ? 0 : 1)
    }
}
