// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import Y2

struct ColorVectorGraphic: View {
    let result: Tm30Result
    @State private var selected: Int?
    @State private var hovering = false

    private static let extent = 1.5
    private static let testColor = Color(.sRGB, red: 0.94, green: 0.31, blue: 0.27)

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let scale = side / (2 * Self.extent)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func screen(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: center.x + x * scale, y: center.y - y * scale)
            }
            func polar(_ radius: Double, _ degrees: Double) -> CGPoint {
                let angle = degrees * .pi / 180
                return screen(radius * cos(angle), radius * sin(angle))
            }
            func circle(_ radius: Double) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius * scale, y: center.y - radius * scale,
                                       width: 2 * radius * scale, height: 2 * radius * scale))
            }

            let frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
            context.stroke(Path(frame), with: .style(.secondary), lineWidth: 1)

            for hue in result.hues {
                let start = 22.5 * Double(hue.number - 1)
                var wedge = Path()
                wedge.move(to: center)
                for step in 0...8 {
                    wedge.addLine(to: polar(Self.extent, start + 22.5 * Double(step) / 8))
                }
                wedge.closeSubpath()
                context.fill(wedge, with: .color(Color(hue.color).opacity(hue.number == selected ? 0.5 : 0.18)))
            }

            context.clip(to: Path(frame))

            for hue in result.hues {
                var spoke = Path()
                spoke.move(to: center)
                spoke.addLine(to: polar(Self.extent, 22.5 * Double(hue.number - 1)))
                context.stroke(spoke, with: .style(.quaternary), lineWidth: 0.5)
            }
            for radius in [0.8, 0.9, 1.1, 1.2] {
                let dashed = radius == 0.8 || radius == 1.2
                context.stroke(circle(radius), with: .style(.tertiary),
                               style: StrokeStyle(lineWidth: 0.75, dash: dashed ? [4, 3] : [1, 3]))
            }
            context.stroke(circle(1), with: .style(.primary), lineWidth: 1.5)

            for hue in result.hues {
                let from = screen(hue.reference.x, hue.reference.y)
                let to = screen(hue.test.x, hue.test.y)
                var arrow = Path()
                arrow.move(to: from)
                arrow.addLine(to: to)
                let length = hypot(to.x - from.x, to.y - from.y)
                if length > 4 {
                    let heading = atan2(to.y - from.y, to.x - from.x)
                    let head = min(8, length / 2)
                    for side in [-0.45, 0.45] {
                        arrow.move(to: to)
                        arrow.addLine(to: CGPoint(x: to.x - head * cos(heading + side),
                                                  y: to.y - head * sin(heading + side)))
                    }
                }
                context.stroke(arrow, with: .color(Color(hue.color)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }

            var outline = Path()
            for (index, hue) in result.hues.enumerated() {
                let point = screen(hue.test.x, hue.test.y)
                if index == 0 { outline.move(to: point) } else { outline.addLine(to: point) }
            }
            outline.closeSubpath()
            context.stroke(outline, with: .color(Self.testColor), style: StrokeStyle(lineWidth: 2, lineJoin: .round))

            for hue in result.hues {
                let label = context.resolve(Text("\(hue.number)").font(.caption.bold()).foregroundStyle(.primary))
                context.draw(label, at: polar(1.38, 22.5 * Double(hue.number - 1) + 11.25))
            }

            func corner(_ text: String, _ value: String, _ anchor: UnitPoint) {
                let name = Text(text).foregroundStyle(.secondary)
                let number = Text(value).font(.caption.monospacedDigit().bold()).foregroundStyle(.primary)
                let label = context.resolve(Text("\(name) \(number)").font(.caption))
                let inset = 6.0
                let point = CGPoint(x: frame.minX + inset + (frame.width - 2 * inset) * anchor.x,
                                    y: frame.minY + inset + (frame.height - 2 * inset) * anchor.y)
                context.draw(label, at: point, anchor: anchor)
            }
            corner("Rf", number(result.rf, 0), UnitPoint(x: 0, y: 0))
            corner("Rg", number(result.rg, 0), UnitPoint(x: 1, y: 0))
            corner("CCT", number(result.cct, 0) + " K", UnitPoint(x: 0, y: 1))
            corner("Duv", number(result.duv, 4), UnitPoint(x: 1, y: 1))
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay {
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let location) = phase {
                            hovering = true
                            selected = bin(at: location, in: geometry.size)
                        } else {
                            hovering = false
                            selected = nil
                        }
                    }
                    .onTapGesture { location in
                        let tapped = bin(at: location, in: geometry.size)
                        // A touch screen has no hover to end the selection, so a repeated tap ends it there.
                        selected = tapped == selected && !hovering ? nil : tapped
                    }
                if let hue = result.hues.first(where: { $0.number == selected }) {
                    Callout(title: "Hue bin \(hue.number)",
                            lines: ["Rf,hj \(number(hue.rf, 1))", "Rcs,hj \(number(hue.rcs, 1)) %",
                                    "Rhs,hj \(number(hue.rhs, 3))"])
                        .position(calloutCenter(hue, in: geometry.size))
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func bin(at location: CGPoint, in size: CGSize) -> Int? {
        let scale = min(size.width, size.height) / (2 * Self.extent)
        let x = (location.x - size.width / 2) / scale
        let y = (size.height / 2 - location.y) / scale
        guard hypot(x, y) <= Self.extent else { return nil }
        let degrees = (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        return min(Int(degrees / 22.5), 15) + 1
    }

    private func calloutCenter(_ hue: Hue, in size: CGSize) -> CGPoint {
        let scale = min(size.width, size.height) / (2 * Self.extent)
        let angle = (22.5 * Double(hue.number - 1) + 11.25) * .pi / 180
        return CGPoint(x: size.width / 2 + 0.55 * scale * cos(angle), y: size.height / 2 - 0.55 * scale * sin(angle))
    }
}
