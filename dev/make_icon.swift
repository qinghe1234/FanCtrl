// FanCtrl App 图标生成器：1024x1024 主图 → PNG
// 用法: swiftc make_icon.swift -o make_icon -framework CoreGraphics && ./make_icon
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let size: CGFloat = 1024
let center = CGPoint(x: size / 2, y: size / 2)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: Int(size), height: Int(size),
    bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

// ---------- 背景：圆角矩形 + 蓝色渐变 ----------
let corner: CGFloat = 232
let bgPath = CGPath(roundedRect: CGRect(x: 0, y: 0, width: size, height: size),
                    cornerWidth: corner, cornerHeight: corner, transform: nil)
ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let gradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [
        color(0.30, 0.58, 1.00),   // 顶部亮蓝
        color(0.13, 0.31, 0.78),   // 中蓝
        color(0.05, 0.14, 0.45),   // 底部深蓝
    ] as CFArray,
    locations: [0, 0.55, 1]
)!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])

// 顶部柔和高光
ctx.setFillColor(color(1, 1, 1, 0.10))
ctx.fillEllipse(in: CGRect(x: -220, y: 560, width: 1500, height: 780))
ctx.restoreGState()

// ---------- 风扇叶片 ----------
let r0: CGFloat = 132   // 轮毂半径
let r1: CGFloat = 415   // 叶尖半径
let w0: CGFloat = 0.19  // 叶根半角
let w1: CGFloat = 0.36  // 叶尖半角（叶片间留出空隙）

func addBlade(angle: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angle)

    let pInL  = CGPoint(x: -r0 * sin(w0), y:  r0 * cos(w0))
    let pInR  = CGPoint(x:  r0 * sin(w0), y:  r0 * cos(w0))
    let pTipL = CGPoint(x: -r1 * sin(w1), y:  r1 * cos(w1))
    let pTipR = CGPoint(x:  r1 * sin(w1), y:  r1 * cos(w1))

    let path = CGMutablePath()
    path.move(to: pInL)
    // 前缘（左侧，外凸）
    path.addQuadCurve(to: pTipL,
                      control: CGPoint(x: (pInL.x + pTipL.x) / 2 - 78, y: (pInL.y + pTipL.y) / 2 + 30))
    // 叶尖（圆润外鼓）
    path.addQuadCurve(to: pTipR,
                      control: CGPoint(x: 0, y: r1 * cos(w1) - 26))
    // 后缘（右侧，内凹）
    path.addQuadCurve(to: pInR,
                      control: CGPoint(x: (pInR.x + pTipR.x) / 2 + 46, y: (pInR.y + pTipR.y) / 2 + 12))
    // 叶根（沿轮毂圆弧，逆时针回起点）
    path.addArc(center: .zero, radius: r0, startAngle: w0, endAngle: CGFloat.pi - w0, clockwise: false)
    path.closeSubpath()

    ctx.setFillColor(color(1, 1, 1, 0.97))
    ctx.addPath(path)
    ctx.fillPath()
    ctx.restoreGState()
}

for i in 0..<6 {
    addBlade(angle: CGFloat(i) * .pi / 3)
}

// ---------- 轮毂 ----------
ctx.setFillColor(color(1, 1, 1, 1))
ctx.fillEllipse(in: CGRect(x: center.x - 128, y: center.y - 128, width: 256, height: 256))
// 轮毂内圈装饰环
ctx.setStrokeColor(color(0.13, 0.31, 0.78, 0.35))
ctx.setLineWidth(10)
ctx.strokeEllipse(in: CGRect(x: center.x - 104, y: center.y - 104, width: 208, height: 208))
// 中心点
ctx.setFillColor(color(0.10, 0.24, 0.62, 1))
ctx.fillEllipse(in: CGRect(x: center.x - 44, y: center.y - 44, width: 88, height: 88))
ctx.setFillColor(color(1, 1, 1, 0.9))
ctx.fillEllipse(in: CGRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36))

// ---------- 保存 PNG ----------
let image = ctx.makeImage()!
let url = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png")
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
print("已生成 \(url.path)")
