import AppKit
import CoreText

let canvasSize = NSSize(width: 1024, height: 500)
let assetRoot = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)

func registerFont(_ filename: String) {
    let url = assetRoot
        .appendingPathComponent("../../ansible_node/app/assets/fonts")
        .appendingPathComponent(filename)
        .standardizedFileURL
    CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
}

registerFont("NotoSerifTC-600.ttf")
registerFont("NotoSansTC-500.ttf")

let serif = { (size: CGFloat) in
    NSFont(name: "NotoSerifTCExtraLight-SemiBold", size: size)
        ?? NSFont.systemFont(ofSize: size, weight: .semibold)
}
let sans = { (size: CGFloat) in
    NSFont(name: "NotoSansTCThin-Medium", size: size)
        ?? NSFont.systemFont(ofSize: size, weight: .medium)
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        calibratedRed: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: alpha
    )
}

func topRect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> NSRect {
    NSRect(x: x, y: canvasSize.height - y - height, width: width, height: height)
}

func load(_ relativePath: String) -> NSImage {
    let url = assetRoot.appendingPathComponent(relativePath).standardizedFileURL
    guard let image = NSImage(contentsOf: url) else {
        fatalError("Unable to load image at \(url.path)")
    }
    return image
}

func drawImageCover(_ image: NSImage, in rect: NSRect) {
    let imageAspect = image.size.width / image.size.height
    let rectAspect = rect.width / rect.height
    let sourceRect: NSRect
    if imageAspect > rectAspect {
        let sourceWidth = image.size.height * rectAspect
        sourceRect = NSRect(
            x: (image.size.width - sourceWidth) / 2,
            y: 0,
            width: sourceWidth,
            height: image.size.height
        )
    } else {
        let sourceHeight = image.size.width / rectAspect
        sourceRect = NSRect(
            x: 0,
            y: (image.size.height - sourceHeight) / 2,
            width: image.size.width,
            height: sourceHeight
        )
    }
    image.draw(in: rect, from: sourceRect, operation: .sourceOver, fraction: 1)
}

func drawRoundedImage(_ image: NSImage, in rect: NSRect, radius: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = color(0x3A2F25, alpha: 0.20)
    shadow.shadowBlurRadius = 18
    shadow.shadowOffset = NSSize(width: 0, height: -7)
    shadow.set()
    color(0xFFFFFF).setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
    drawImageCover(image, in: rect)
    NSGraphicsContext.restoreGraphicsState()

    color(0xFFFFFF, alpha: 0.78).setStroke()
    let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
    border.lineWidth = 1
    border.stroke()
}

func drawText(
    _ text: String,
    in rect: NSRect,
    font: NSFont,
    color: NSColor,
    lineSpacing: CGFloat = 0,
    alignment: NSTextAlignment = .left
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineSpacing = lineSpacing
    paragraph.lineBreakMode = .byWordWrapping
    let value = NSAttributedString(string: text, attributes: [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraph,
        .kern: 0.2,
    ])
    value.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
}

func render(locale: String, headline: String, subline: String, output: String) {
    let background = load("feature-background-generated-v2.png")
    let appIcon = load("../../ansible_node/app/ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png")
    let feed = load("phone-screenshots/b01_timeline_feed.png")
    let detail = load("phone-screenshots/d01_content_detail.png")

    let image = NSImage(size: canvasSize)
    image.lockFocus()
    guard let context = NSGraphicsContext.current else { fatalError("Missing graphics context") }
    context.imageInterpolation = .high

    drawImageCover(background, in: NSRect(origin: .zero, size: canvasSize))

    // A quiet translucent field keeps the message readable across Play crops.
    color(0xF4F3EC, alpha: 0.48).setFill()
    NSBezierPath(roundedRect: topRect(54, 38, 510, 424), xRadius: 34, yRadius: 34).fill()

    // Real app UI, shown as frameless cards rather than device mockups.
    drawRoundedImage(feed, in: topRect(585, 42, 238, 423), radius: 24)
    drawRoundedImage(detail, in: topRect(744, 68, 208, 370), radius: 22)

    // Restrained brand lockup so it extends rather than duplicates the app icon.
    let iconRect = topRect(76, 62, 54, 54)
    appIcon.draw(in: iconRect, from: NSRect(origin: .zero, size: appIcon.size), operation: .sourceOver, fraction: 1)
    drawText("Elix", in: topRect(146, 58, 330, 66), font: serif(44), color: color(0x22230C))

    if locale == "zh-TW" {
        drawText(headline, in: topRect(76, 158, 470, 132), font: serif(44), color: color(0x171807), lineSpacing: 5)
        drawText(subline, in: topRect(78, 318, 470, 62), font: sans(20), color: color(0x5D5C54), lineSpacing: 5)
    } else {
        drawText(headline, in: topRect(76, 144, 470, 166), font: serif(42), color: color(0x171807), lineSpacing: 1)
        drawText(subline, in: topRect(78, 328, 470, 64), font: sans(19), color: color(0x5D5C54), lineSpacing: 4)
    }

    image.unlockFocus()

    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        fatalError("Unable to encode PNG")
    }
    try! png.write(to: assetRoot.appendingPathComponent(output), options: .atomic)
}

func stripAlpha(_ filename: String) {
    let input = assetRoot.appendingPathComponent(filename)
    let temporary = assetRoot.appendingPathComponent(".\(filename).rgb.png")
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    task.arguments = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-i", input.path, "-frames:v", "1", "-pix_fmt", "rgb24", temporary.path,
    ]
    try! task.run()
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { fatalError("Unable to remove PNG alpha channel") }
    _ = try! FileManager.default.replaceItemAt(input, withItemAt: temporary)
}

render(
    locale: "zh-TW",
    headline: "你的話、你的圈、\n你的鑰匙。",
    subline: "本機優先 · 自持身份 · 公開討論",
    output: "feature-graphic-zh-TW-v2.png"
)

render(
    locale: "en-US",
    headline: "Your words.\nYour circle.\nYour keys.",
    subline: "Local-first discussions\nwith user-controlled identity",
    output: "feature-graphic-en-US-v2.png"
)

stripAlpha("feature-graphic-zh-TW-v2.png")
stripAlpha("feature-graphic-en-US-v2.png")
