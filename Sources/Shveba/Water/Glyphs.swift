import AppKit
import CoreText
import Metal

/// Distance fields for the clock's digits, in SF Rounded.
nonisolated enum Glyphs {
    static let characters: [Character] = Array("0123456789:")
    static let blank = characters.count
    /// The tile a glyph is drawn in, in ems.
    static let tile = CGSize(width: 0.90, height: 1.12)
    /// Digit height, in ems. SF's digits are as tall as its capitals.
    static let digitHeight: CGFloat = 0.705

    static func advance(_ index: Int) -> CGFloat { index == 10 ? 0.30 : 0.625 }

    static func index(of character: Character) -> Int { characters.firstIndex(of: character) ?? blank }

    static func makeTexture(_ device: MTLDevice, _ queue: MTLCommandQueue) -> MTLTexture? {
        let em = 640.0, scale = 2
        let width = Int(tile.width * em), height = Int(tile.height * em)
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = .r16Float
        descriptor.width = width / scale
        descriptor.height = height / scale
        descriptor.arrayLength = characters.count + 1
        descriptor.mipmapLevelCount = 5
        guard let texture = device.makeTexture(descriptor: descriptor), let commands = queue.makeCommandBuffer() else { return nil }

        let base = NSFont.systemFont(ofSize: em, weight: .semibold)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: em) } ?? base
        nonisolated(unsafe) let target = texture
        nonisolated(unsafe) let face = font as CTFont
        DispatchQueue.concurrentPerform(iterations: characters.count + 1) { slice in
            let field = slice == blank
                ? [Float16](repeating: 0.2, count: (width / scale) * (height / scale))
                : distanceField(characters[slice], face, width, height, scale)
            field.withUnsafeBytes {
                target.replace(region: MTLRegionMake2D(0, 0, width / scale, height / scale), mipmapLevel: 0, slice: slice,
                               withBytes: $0.baseAddress!, bytesPerRow: width / scale * 2, bytesPerImage: 0)
            }
        }
        let blit = commands.makeBlitCommandEncoder()
        blit?.generateMipmaps(for: texture)
        blit?.endEncoding()
        commands.commit()
        return texture
    }

    private static func distanceField(_ character: Character, _ font: CTFont, _ width: Int, _ height: Int, _ scale: Int) -> [Float16] {
        var unit = Array(String(character).utf16), glyph = CGGlyph()
        CTFontGetGlyphsForCharacters(font, &unit, &glyph, 1)
        var mask = [UInt8](repeating: 0, count: width * height)
        mask.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return }
            // Centering on the ink also lifts the colon to the middle of the digits, as on the lock screen.
            let ink = path.boundingBoxOfPath
            context.translateBy(x: CGFloat(width) / 2 - ink.midX, y: CGFloat(height) / 2 - ink.midY)
            context.addPath(path)
            context.setFillColor(gray: 1, alpha: 1)
            context.fillPath()
        }
        let outside = squaredDistance(mask, width, height) { $0 > 127 }
        let inside = squaredDistance(mask, width, height) { $0 <= 127 }

        let w = width / scale, h = height / scale
        var result = [Float16](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                var sum: Float = 0
                for sy in 0..<scale {
                    for sx in 0..<scale {
                        let i = (y * scale + sy) * width + x * scale + sx
                        sum += outside[i].squareRoot() - inside[i].squareRoot()
                    }
                }
                result[y * w + x] = Float16(sum / Float(scale * scale) / Float(height))
            }
        }
        return result
    }

    /// Exact Euclidean distance transform (Felzenszwalb and Huttenlocher), columns then rows.
    private static func squaredDistance(_ mask: [UInt8], _ width: Int, _ height: Int, _ isSource: (UInt8) -> Bool) -> [Float] {
        var grid = mask.map { isSource($0) ? Float(0) : Float(1e9) }
        let longest = max(width, height)
        var line = [Float](repeating: 0, count: longest)
        var hull = [Int](repeating: 0, count: longest)
        var bounds = [Float](repeating: 0, count: longest + 1)

        func transform(start: Int, stride: Int, count: Int) {
            for i in 0..<count { line[i] = grid[start + i * stride] }
            var k = 0
            hull[0] = 0
            bounds[0] = -.infinity
            bounds[1] = .infinity
            for q in 1..<count {
                var s: Float
                repeat {
                    let v = hull[k]
                    s = ((line[q] + Float(q * q)) - (line[v] + Float(v * v))) / Float(2 * (q - v))
                    if s <= bounds[k] { k -= 1 } else { break }
                } while k >= 0
                k += 1
                hull[k] = q
                bounds[k] = s
                bounds[k + 1] = .infinity
            }
            k = 0
            for q in 0..<count {
                while bounds[k + 1] < Float(q) { k += 1 }
                let offset = Float(q - hull[k])
                grid[start + q * stride] = offset * offset + line[hull[k]]
            }
        }
        for x in 0..<width { transform(start: x, stride: width, count: height) }
        for y in 0..<height { transform(start: y * width, stride: 1, count: width) }
        return grid
    }
}
