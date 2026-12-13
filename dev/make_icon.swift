// FanCtrl App 图标生成器：把菜单栏同一个图标（SF Symbol「fan.fill」）做成 App 图标
// 用法: swiftc -sdk "$SDKROOT" make_icon.swift -o make_icon -framework AppKit -framework CoreGraphics
//       ./make_icon [输出路径，默认 icon_1024.png]
import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// 与菜单栏保持一致的符号名（FanCtrlApp.swift 里 connected 状态用的就是 fan.fill）
let symbolName = "fan.fill"
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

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

// ---------- 背景：圆角矩形（squircle 近似）+ 蓝色渐变 ----------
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

// 背景外沿描一圈更亮的边，让圆角在浅色 Dock/桌面背景下更清楚
ctx.setStrokeColor(color(1, 1, 1, 0.16))
ctx.setLineWidth(6)
ctx.addPath(CGPath(roundedRect: CGRect(x: 3, y: 3, width: size - 6, height: size - 6),
                   cornerWidth: corner - 3, cornerHeight: corner - 3, transform: nil))
ctx.strokePath()

// ---------- 前景：SF Symbol 字形（白色） ----------
// 大字号拿到矢量解析度，再按 targetBox 缩放绘制
let config = NSImage.SymbolConfiguration(pointSize: 720, weight: .regular, scale: .large)
guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
    .withSymbolConfiguration(config) else {
    FileHandle.standardError.write("找不到 SF Symbol \(symbolName)\n".data(using: .utf8)!)
    exit(1)
}
var proposed = CGRect(origin: .zero, size: symbol.size)
guard let glyph = symbol.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
    FileHandle.standardError.write("无法把 SF Symbol \(symbolName) 转成 CGImage\n".data(using: .utf8)!)
    exit(1)
}

// 字形占画布的比例：留足边距，视觉上接近系统 App 图标
let glyphSide = size * 0.62
let box = CGRect(x: (size - glyphSide) / 2, y: (size - glyphSide) / 2,
                 width: glyphSide, height: glyphSide)

// 先把字形染成纯白（离屏 context：铺白底 + 用字形 alpha 取交集），
// 得到一张"白色字形 + 透明背景"的图，后续画阴影时阴影只会跟着字形走。
func tintWhite(_ glyph: CGImage, side: CGFloat) -> CGImage {
    let n = Int(side)
    let off = CGContext(data: nil, width: n, height: n,
                        bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    off.setFillColor(color(1, 1, 1, 1))
    off.fill(CGRect(x: 0, y: 0, width: side, height: side))
    off.setBlendMode(.destinationIn)
    off.draw(glyph, in: CGRect(x: 0, y: 0, width: side, height: side))
    return off.makeImage()!
}

let whiteGlyph = tintWhite(glyph, side: glyphSide)

// 1) 轻微投影（让纯白字形在浅蓝上也有层次）
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 30, color: color(0, 0.05, 0.25, 0.38))
ctx.draw(whiteGlyph, in: box)
ctx.restoreGState()

// 2) 白色字形本体
ctx.draw(whiteGlyph, in: box)

// ---------- 保存 PNG ----------
let image = ctx.makeImage()!
let url = URL(fileURLWithPath: outPath)
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else {
    FileHandle.standardError.write("写入失败: \(url.path)\n".data(using: .utf8)!)
    exit(1)
}
print("已生成 \(url.path)（字形: \(symbolName)，\(Int(image.width))x\(Int(image.height))）")
