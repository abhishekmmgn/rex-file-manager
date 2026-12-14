// Draws font glyphs as alpha masks: swift masks.swift FONT OUTDIR SIZE HEX...
// Each glyph becomes OUTDIR/<HEX>.a8, SIZE*SIZE bytes of coverage, centred on
// its own bounds and scaled to the font's em box.
import CoreGraphics
import CoreText
import Foundation

let args = CommandLine.arguments
let size = Int(args[3])!
let data = try! Data(contentsOf: URL(fileURLWithPath: args[1])) as CFData
let descriptor = CTFontManagerCreateFontDescriptorFromData(data)!
// Seti draws its icons at 150% of the text size, filling about this much of a line.
let em = CGFloat(size) * 1.0
let font = CTFontCreateWithFontDescriptor(descriptor, em, nil)
try? FileManager.default.createDirectory(atPath: args[2], withIntermediateDirectories: true)

for hex in args[4...] {
  var char = UniChar(UInt16(hex, radix: 16)!)
  var glyph = CGGlyph(0)
  guard CTFontGetGlyphsForCharacters(font, &char, &glyph, 1) else {
    FileHandle.standardError.write("no glyph for \(hex)\n".data(using: .utf8)!)
    continue
  }
  var bounds = CGRect.zero
  CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyph, &bounds, 1)
  var pixels = [UInt8](repeating: 0, count: size * size)
  let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
  context.setShouldAntialias(true)
  var position = CGPoint(x: (CGFloat(size) - bounds.width) / 2 - bounds.minX,
                         y: (CGFloat(size) - bounds.height) / 2 - bounds.minY)
  CTFontDrawGlyphs(font, &glyph, &position, 1, context)
  // CoreGraphics rows run bottom-up in memory order already matching top-down output.
  try! Data(pixels).write(to: URL(fileURLWithPath: "\(args[2])/\(hex).a8"))
}
