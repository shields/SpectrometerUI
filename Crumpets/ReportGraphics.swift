// SPDX-FileCopyrightText: © 2026 Michael Shields
// SPDX-License-Identifier: BSD-3-Clause

import SwiftUI
import Y2

private let figureGray = Color(.sRGB, white: 0.4)
private let boundaryGray = Color(.sRGB, red: 166 / 255, green: 166 / 255, blue: 166 / 255)
private let testLineColor = Color(.sRGB, red: 240 / 255, green: 80 / 255, blue: 70 / 255)

private func closedCurve(through points: [CGPoint]) -> Path {
    var path = Path()
    let count = points.count
    guard count > 2 else { return path }
    path.move(to: points[0])
    for index in 0..<count {
        let before = points[(index + count - 1) % count]
        let start = points[index]
        let end = points[(index + 1) % count]
        let after = points[(index + 2) % count]
        path.addCurve(to: end,
                      control1: CGPoint(x: start.x + (end.x - before.x) / 6, y: start.y + (end.y - before.y) / 6),
                      control2: CGPoint(x: end.x - (after.x - start.x) / 6, y: end.y - (after.y - start.y) / 6))
    }
    path.closeSubpath()
    return path
}

struct ColorVectorGraphic: View {
    let result: Tm30Result
    @State private var selected: Int?
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    private static let extent = 1.5
    private static let minimumSide = 142.0

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Spacer()
                Text(result.designIntent.code).font(.title3.monospaced().bold())
                    .copyMenu(result.designIntent.code)
            }
            plot
            HStack {
                Text("CCT \(number(result.cct, 0)) K")
                Spacer()
                Text("Duv \(number(result.duv, 4))")
            }
            .font(.body.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    // A small plot has room for only the smallest text: any larger, and the value in a corner runs into the
    // number of the hue bin beside it.
    private static func textSize(side: Double) -> Double {
        10 + 7 * min(max((side - 200) / 300, 0), 1)
    }

    private var plot: some View {
        let labelColor = contrast == .increased ? Color.black : figureGray
        return Canvas { context, size in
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
            context.clip(to: Path(frame))
            let textSize = Self.textSize(side: side)

            let wrap = Self.wrapColor(result.hues)
            var stops = [Gradient.Stop(color: wrap, location: 0)]
            for hue in result.hues.reversed() {
                stops.append(Gradient.Stop(color: Color(hue.vectorColor),
                                           location: 1 - (22.5 * Double(hue.number) - 11.25) / 360))
            }
            stops.append(Gradient.Stop(color: wrap, location: 1))
            context.fill(Path(frame), with: .conicGradient(Gradient(stops: stops), center: center, angle: .zero))
            context.fill(Path(frame), with: .color(.white.opacity(0.35)))
            context.fill(Path(frame), with: .radialGradient(
                Gradient(stops: [.init(color: .white, location: 0), .init(color: .white.opacity(0.6), location: 0.3),
                                 .init(color: .white.opacity(0), location: 1)]),
                center: center, startRadius: 0, endRadius: 1.5 * scale))

            if let hue = result.hues.first(where: { $0.number == selected }) {
                var wedge = Path()
                wedge.move(to: center)
                let start = 22.5 * Double(hue.number - 1)
                for step in 0...8 {
                    wedge.addLine(to: polar(2 * Self.extent, start + 22.5 * Double(step) / 8))
                }
                wedge.closeSubpath()
                context.fill(wedge, with: .color(.white.opacity(0.4)))
            }

            for radius in [0.8, 0.9, 1.1, 1.2] {
                context.stroke(circle(radius), with: .color(.white), lineWidth: 0.5)
            }
            for index in 0..<16 {
                var boundary = Path()
                boundary.move(to: polar(0.02, 22.5 * Double(index)))
                boundary.addLine(to: polar(2.2, 22.5 * Double(index)))
                context.stroke(boundary, with: .color(boundaryGray), style: StrokeStyle(lineWidth: 0.75, dash: [4, 3]))
            }
            context.stroke(circle(1), with: .color(.black), lineWidth: 1.25)

            let testPoints = result.hues.map { screen($0.test.x, $0.test.y) }
            context.stroke(closedCurve(through: testPoints), with: .color(testLineColor),
                           style: StrokeStyle(lineWidth: 2, lineJoin: .round))

            for hue in result.hues {
                let from = screen(hue.reference.x, hue.reference.y)
                let tip = screen(hue.test.x, hue.test.y)
                let length = hypot(tip.x - from.x, tip.y - from.y)
                let heading = length > 1e-6
                    ? atan2(tip.y - from.y, tip.x - from.x) : atan2(-hue.reference.y, hue.reference.x)
                let head = min(7, max(0.8 * length, 1.5))
                let base = CGPoint(x: tip.x - head * cos(heading), y: tip.y - head * sin(heading))
                let color = Color(hue.vectorColor)
                if length > head {
                    var shaft = Path()
                    shaft.move(to: from)
                    shaft.addLine(to: base)
                    context.stroke(shaft, with: .color(color), lineWidth: 1.5)
                }
                let half = 0.4 * head
                var triangle = Path()
                triangle.move(to: tip)
                triangle.addLine(to: CGPoint(x: base.x - half * sin(heading), y: base.y + half * cos(heading)))
                triangle.addLine(to: CGPoint(x: base.x + half * sin(heading), y: base.y - half * cos(heading)))
                triangle.closeSubpath()
                context.fill(triangle, with: .color(color))
            }

            for hue in result.hues {
                let label = context.resolve(Text("\(hue.number)").font(.system(size: textSize, weight: .medium))
                    .foregroundStyle(labelColor))
                context.draw(label, at: polar(1.38, 22.5 * Double(hue.number - 1) + 11.25))
            }

            func corner(_ symbol: String, _ value: String, _ anchor: UnitPoint) {
                let name = Text(symbol).font(.system(size: textSize)).foregroundStyle(labelColor)
                let figure = Text(value).font(.system(size: 1.2 * textSize, weight: .bold).monospacedDigit())
                    .foregroundStyle(.black)
                let label = context.resolve(Text("\(name) \(figure)"))
                let inset = 5.0
                let point = CGPoint(x: frame.minX + inset + (frame.width - 2 * inset) * anchor.x,
                                    y: frame.minY + inset + (frame.height - 2 * inset) * anchor.y)
                context.draw(label, at: point, anchor: anchor)
            }
            let first = result.hues[0]
            corner("Rf", number(result.rf, 0), UnitPoint(x: 0, y: 0))
            corner("Rg", number(result.rg, 0), UnitPoint(x: 1, y: 0))
            corner("Rf,h1", number(first.rf, 0), UnitPoint(x: 0, y: 1))
            corner("Rcs,h1", number(first.rcs, 0) + "%", UnitPoint(x: 1, y: 1))
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(minWidth: Self.minimumSide, minHeight: Self.minimumSide)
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
                    #if os(iOS)
                    .gesture(HorizontalPan { location in
                        if let bin = bin(at: location, in: geometry.size) { selected = bin }
                    })
                    #endif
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

    private static func wrapColor(_ hues: [Hue]) -> Color {
        guard let first = hues.first?.vectorColor, let last = hues.last?.vectorColor else { return .white }
        func mid(_ a: UInt8, _ b: UInt8) -> Double { (Double(a) + Double(b)) / 510 }
        return Color(.sRGB, red: mid(first.red, last.red), green: mid(first.green, last.green),
                     blue: mid(first.blue, last.blue))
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
