import AppKit
import Foundation

// 从矢量源文件渲染标准与 Retina 尺寸。输出内容中不嵌入输入路径或构建机器信息。
guard CommandLine.arguments.count == 3,
      let image = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fatalError("用法：swift 图标.swift AppIcon.svg LightShift.icns")
}
func length(_ value: Int) -> Data {
    var n = UInt32(value).bigEndian
    return withUnsafeBytes(of:&n) { Data($0) }
}
func render(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0)!
    let canvas = NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = canvas
    canvas.imageInterpolation = .high
    let rect = NSRect(x:0, y:0, width:side, height:side)
    NSColor.clear.setFill()
    rect.fill(using:.copy)
    image.draw(in:rect, from:.zero, operation:.sourceOver, fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using:.png, properties:[:])!
}
var chunks = Data()
for (kind, side) in [("icp4",16),("icp5",32),("ic07",128),("ic08",256),("ic09",512),
                     ("ic11",32),("ic12",64),("ic13",256),("ic14",512),("ic10",1024)] {
    let png = render(side)
    chunks += Data(kind.utf8) + length(8 + png.count) + png
}
let icon = Data("icns".utf8) + length(8 + chunks.count) + chunks
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[2]),options:.withoutOverwriting)
