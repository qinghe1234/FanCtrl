import SwiftUI

/// 迷你功耗曲线：把最近的功耗采样画成一条折线（带淡色填充）。
struct Sparkline: View {
    let values: [Double]
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            let points = normalizedPoints(in: geo.size)
            if points.count > 1 {
                ZStack {
                    areaPath(points, height: geo.size.height)
                        .fill(color.opacity(0.12))
                    linePath(points)
                        .stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                }
            } else {
                // 采样不足时画一条基线占位
                Path { p in
                    p.move(to: CGPoint(x: 0, y: geo.size.height - 1))
                    p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height - 1))
                }
                .stroke(color.opacity(0.25), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }

    /// 将采样值映射到视图坐标；纵轴按当前窗口自适应（最小跨度 5 W，避免噪声放大）。
    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let lo = values.min() ?? 0
        let hi = values.max() ?? 0
        let span = max(hi - lo, 5)
        let mid = (hi + lo) / 2
        let minY = mid - span / 2
        let stepX = size.width / CGFloat(values.count - 1)
        let inset: CGFloat = 1.5
        let usable = max(size.height - inset * 2, 1)
        return values.enumerated().map { i, v in
            let y = (v - minY) / span
            return CGPoint(x: CGFloat(i) * stepX,
                           y: inset + usable * (1 - CGFloat(y)))
        }
    }

    private func linePath(_ points: [CGPoint]) -> Path {
        Path { p in
            p.move(to: points[0])
            for pt in points.dropFirst() { p.addLine(to: pt) }
        }
    }

    private func areaPath(_ points: [CGPoint], height: CGFloat) -> Path {
        Path { p in
            p.move(to: CGPoint(x: points[0].x, y: height))
            for pt in points { p.addLine(to: pt) }
            p.addLine(to: CGPoint(x: points[points.count - 1].x, y: height))
            p.closeSubpath()
        }
    }
}
