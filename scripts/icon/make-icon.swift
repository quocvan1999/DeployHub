// Vẽ icon DeployHub 1024x1024: đám mây trắng có mũi tên đẩy lên khoét rỗng, nền gradient xanh.
// Chạy: swift scripts/icon/make-icon.swift <đường-dẫn-png>
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size: CGFloat = 1024
let canvas = NSRect(x: 0, y: 0, width: size, height: size)

// Squircle chuẩn macOS (kích thước 824 trong khung 1024).
let inset: CGFloat = 100
let tile = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

let background = NSGradient(colors: [
    NSColor(calibratedRed: 0.36, green: 0.68, blue: 1.00, alpha: 1),
    NSColor(calibratedRed: 0.05, green: 0.36, blue: 0.86, alpha: 1),
])!

// Đám mây: hợp của các hình tròn và đáy bo tròn.
let cloud = NSBezierPath()
cloud.appendOval(in: NSRect(x: 352, y: 470, width: 300, height: 300))
cloud.appendOval(in: NSRect(x: 230, y: 400, width: 230, height: 230))
cloud.appendOval(in: NSRect(x: 540, y: 410, width: 250, height: 250))
cloud.appendRoundedRect(NSRect(x: 260, y: 330, width: 504, height: 200), xRadius: 100, yRadius: 100)

let image = NSImage(size: canvas.size)
image.lockFocus()

background.draw(in: tilePath, angle: -90)

// Bóng nhẹ dưới đám mây.
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.22)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -14)
shadow.set()
NSColor.white.setFill()
cloud.fill()
NSGraphicsContext.restoreGraphicsState()

// Mũi tên khoét rỗng: vẽ lại nền gradient đúng vị trí bên trong mũi tên.
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 512, y: 580))
arrow.line(to: NSPoint(x: 615, y: 470))
arrow.line(to: NSPoint(x: 565, y: 470))
arrow.line(to: NSPoint(x: 565, y: 360))
arrow.line(to: NSPoint(x: 459, y: 360))
arrow.line(to: NSPoint(x: 459, y: 470))
arrow.line(to: NSPoint(x: 409, y: 470))
arrow.close()

NSGraphicsContext.saveGraphicsState()
arrow.addClip()
background.draw(in: tilePath, angle: -90)
NSGraphicsContext.restoreGraphicsState()

image.unlockFocus()

let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Đã vẽ \(out)")
