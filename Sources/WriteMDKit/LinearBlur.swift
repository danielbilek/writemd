/* A Gaussian blur in linear light, as Core Image's, made with Accelerate: a picture's colours are turned from sRGB to
   linear light, blurred one at a time (each a plane of floats, so the memory is a few bytes a pixel), and turned back.
   A picture with transparency is blurred premultiplied, as Core Image does. */
import Accelerate
import CoreGraphics

nonisolated enum LinearBlur {
  static func decode(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4) }
  static func encode(_ l: Float) -> Float { l <= 0.0031308 ? l * 12.92 : 1.055 * powf(l, 1 / 2.4) - 0.055 }

  /// sRGB's 256 steps in linear light.
  private static let toLinear: [Float] = (0..<256).map { decode(Float($0) / 255) }
  /// Linear light, in 65536 steps, as an sRGB byte: fine enough that no step of the 255 is missed.
  private static let toSRGB: [UInt8] = (0...65535).map { UInt8((encode(Float($0) / 65535) * 255).rounded()) }
  private static func byte(_ linear: Float) -> UInt8 { toSRGB[Int(min(1, max(0, linear)) * 65535 + 0.5)] }

  /// `image` blurred by `sigma` of its own pixels, its edges going on as they are; nil when it cannot be made.
  static func apply(_ image: CGImage, sigma: Float) -> CGImage? {
    let width = image.width, height = image.height, count = width * height
    guard width > 0, height > 0, sigma > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    let info = opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
    // The picture's pixels, in sRGB, read by Accelerate. Drawn into a bitmap context instead, each picture just decoded
    // left a copy of itself in a cache of the system's: switching to a blurred profile again and again took a few
    // megabytes more each time, up to about 55 MB.
    var format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: Unmanaged.passUnretained(srgb),
                                      bitmapInfo: CGBitmapInfo(rawValue: info.rawValue), version: 0, decode: nil, renderingIntent: .defaultIntent)
    // The memory worked in is the system's, asked for and given back here: from malloc, these blocks of a picture's size
    // were kept after the blur, and switching to a blurred profile again and again took 3 MB more each time.
    guard let pixelMemory = Scratch(bytes: count * 4), let sourceMemory = Scratch(bytes: count * 4),
          let resultMemory = Scratch(bytes: count * 4) else { return nil }
    var buffer = vImage_Buffer(data: pixelMemory.pointer, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
    guard vImageBuffer_InitWithCGImage(&buffer, &format, nil, image, vImage_Flags(kvImageNoAllocate)) == kvImageNoError else { return nil }
    // only their pointers are used below: kept until the end, not let go after their last mention
    defer { withExtendedLifetime((pixelMemory, sourceMemory, resultMemory)) {} }
    let pixels = pixelMemory.pointer.assumingMemoryBound(to: UInt8.self)
    func at(_ i: Int) -> Int { i * 4 }

    let radius = max(1, Int((sigma * 3).rounded(.up)))
    var kernel = (-radius...radius).map { expf(-Float($0 * $0) / (2 * sigma * sigma)) }
    let total = kernel.reduce(0, +)
    kernel = kernel.map { $0 / total }

    let source = sourceMemory.pointer.assumingMemoryBound(to: Float.self), result = resultMemory.pointer.assumingMemoryBound(to: Float.self)
    func blur() -> Bool {
      kernel.withUnsafeBufferPointer { k in
        var input = vImage_Buffer(data: source, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
        var output = vImage_Buffer(data: result, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
        return vImageSepConvolve_PlanarF(&input, &output, nil, 0, 0, k.baseAddress!, UInt32(k.count), k.baseAddress!, UInt32(k.count),
                                         0, 0, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
      }
    }

    // transparency is blurred first; each colour is then blurred as it is in front of it
    let alphaMemory = opaque ? nil : Scratch(bytes: count * 4)
    if !opaque, alphaMemory == nil { return nil }
    defer { withExtendedLifetime(alphaMemory) {} }
    let alpha = alphaMemory?.pointer.assumingMemoryBound(to: Float.self) ?? result
    if !opaque {
      for i in 0..<count { source[i] = Float(pixels[at(i) + 3]) / 255 }
      guard blur() else { return nil }
      alpha.update(from: result, count: count)
    }
    for channel in 0..<3 {
      if opaque {
        toLinear.withUnsafeBufferPointer { table in
          for i in 0..<count { source[i] = table[Int(pixels[at(i) + channel])] }
        }
      } else {
        for i in 0..<count {
          let a = Float(pixels[at(i) + 3])
          source[i] = a == 0 ? 0 : decode(min(1, Float(pixels[at(i) + channel]) / a)) * a / 255
        }
      }
      guard blur() else { return nil }
      if opaque {
        for i in 0..<count { pixels[at(i) + channel] = byte(result[i]) }
      } else {
        for i in 0..<count {
          let a = min(1, max(0, alpha[i]))
          pixels[at(i) + channel] = a <= 0 ? 0 : UInt8((encode(min(1, max(0, result[i] / a))) * a * 255).rounded())
        }
      }
    }
    if !opaque {
      for i in 0..<count { pixels[at(i) + 3] = UInt8((min(1, max(0, alpha[i])) * 255).rounded()) }
    }
    return vImageCreateCGImageFromBuffer(&buffer, &format, nil, nil, vImage_Flags(kvImageNoFlags), nil)?.takeRetainedValue()
  }
}

/// Memory straight from the system, given back to it when this goes.
private nonisolated final class Scratch {
  let pointer: UnsafeMutableRawPointer
  private let size: Int
  init?(bytes: Int) {
    size = max(bytes, 1)
    guard let made = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0), made != MAP_FAILED else { return nil }
    pointer = made
  }
  deinit { munmap(pointer, size) }
}
