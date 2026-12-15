import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Testing
@testable import WriteMDKit

/// The blur made with Accelerate looks as Core Image's did: within two steps in 255 in each colour (Core Image works
/// in half-precision floats), and less than a third of a step on average.
struct LinearBlurTests {
  /// Stripes, a gradient and a few colours: the hard case for a blur, with edges both sharp and soft.
  static func picture(width: Int, height: Int, transparent: Bool) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: (transparent ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    if transparent { context.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
    for x in stride(from: 0, to: width, by: 12) {
      context.setFillColor(CGColor(srgbRed: CGFloat(x) / CGFloat(width), green: x % 24 == 0 ? 1 : 0, blue: 0.4, alpha: transparent ? 0.6 : 1))
      context.fill(CGRect(x: x, y: 0, width: 6, height: height / 2))
    }
    let gradient = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), CGColor(srgbRed: 1, green: 0.9, blue: 0.2, alpha: transparent ? 0.3 : 1)] as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height / 2), end: CGPoint(x: width, y: height), options: [])
    return context.makeImage()!
  }

  static func bytes(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return data
  }

  static func coreImage(_ image: CGImage, sigma: CGFloat) -> CGImage {
    let input = CIImage(cgImage: image)
    let output = input.clampedToExtent().applyingGaussianBlur(sigma: Double(sigma)).cropped(to: input.extent)
    return CIContext(options: [.cacheIntermediates: false]).createCGImage(output, from: input.extent)!
  }

  @Test(arguments: [(false, 2.0), (false, 8.0), (false, 30.0), (true, 2.0), (true, 8.0)])
  func theBlurIsCoreImagesWithinTwoSteps(transparent: Bool, sigma: Double) throws {
    let picture = Self.picture(width: 300, height: 200, transparent: transparent)
    let ours = try #require(LinearBlur.apply(picture, sigma: Float(sigma)))
    #expect(ours.width == 300 && ours.height == 200)
    let a = Self.bytes(ours), b = Self.bytes(Self.coreImage(picture, sigma: sigma))
    var largest = 0, total = 0
    for i in 0..<a.count { let d = abs(Int(a[i]) - Int(b[i])); largest = max(largest, d); total += d }
    #expect(largest <= 2, "largest difference \(largest) of 255")
    #expect(Double(total) / Double(a.count) < 0.3, "average difference \(Double(total) / Double(a.count))")
  }

  static func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
    return Int(info.phys_footprint)
  }

  /// A picture decoded afresh each time, as a switch to a blurred profile decodes it, blurred 25 times: the memory the
  /// blur worked in goes back each time. From malloc, it was kept, 3 MB more a time.
  @Test func blurringFreshPicturesAgainAndAgainKeepsNoMemory() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("writemd-blur-\(UUID().uuidString).jpg")
    defer { try? FileManager.default.removeItem(at: file) }
    let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, Self.picture(width: 800, height: 534, transparent: false), nil)
    #expect(CGImageDestinationFinalize(destination))
    func blurFresh() {
      autoreleasepool {
        let source = CGImageSourceCreateWithURL(file as CFURL, nil)!
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 800,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceShouldCache: false]
        _ = LinearBlur.apply(CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)!, sigma: 4)
      }
    }
    for _ in 0..<5 { blurFresh() }   // what is made once, the first times
    let before = Self.footprint()
    for _ in 0..<25 { blurFresh() }
    let grown = (Self.footprint() - before) / 1_048_576
    #expect(grown < 15, "grew \(grown) MB over 25 blurs")
  }
}
