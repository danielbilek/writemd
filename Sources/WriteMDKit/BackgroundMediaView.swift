/* The picture or the film behind the window's content: filling it to its edges, cropped not stretched, with the
   window's own corners. A film plays silently, over and over. */
import AVFoundation
import AppKit

final class BackgroundMediaView: NSView {
  private var shown: BackgroundMedia?
  private var player: AVQueuePlayer?
  private var looper: AVPlayerLooper?
  private var playerLayer: AVPlayerLayer?
  private let imageLayer = CALayer()
  /// The window's own corner, which the picture reaches into.
  var cornerRadius: CGFloat = 10 { didSet { layer?.cornerRadius = cornerRadius } }

  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 10
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true
    imageLayer.contentsGravity = .resizeAspectFill
    imageLayer.masksToBounds = true
    layer?.addSublayer(imageLayer)
  }
  required init?(coder: NSCoder) { fatalError() }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    imageLayer.frame = bounds
    playerLayer?.frame = bounds
    CATransaction.commit()
    // a picture asked for before the view had a size is decoded now that it has one
    if awaitingSize, bounds.width > 0, bounds.height > 0, let media = shown { awaitingSize = false; showImage(media) }
  }
  private var awaitingSize = false

  /// The longest side, in pixels, the picture is decoded to now.
  private(set) var decodedSide = 0
  private var redecode: Timer?

  /// The longest side a picture of `size` needs to cover the view as it is now, on this screen; a tenth more, so that
  /// a small change of the window's size needs no new picture; never more than the picture has.
  func neededSide(for size: CGSize) -> Int {
    guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return 0 }
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    let cover = max(bounds.width / size.width, bounds.height / size.height) * scale
    let needed = max(size.width, size.height) * cover * 1.1
    return Int(min(max(size.width, size.height), needed).rounded(.up))
  }

  override func viewDidEndLiveResize() {
    super.viewDidEndLiveResize()
    refitPicture()
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    // a window made larger shows a picture decoded for a smaller one, stretched, until it has stopped changing
    redecode?.invalidate()
    redecode = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.refitPicture() }
    }
  }

  /// Decodes the picture again when the view has grown past what it was decoded for, or shrunk to under half of it.
  private func refitPicture() {
    guard let media = shown, media.kind == .image, let size = Self.pixelSize(of: media.path) else { return }
    let needed = neededSide(for: size)
    guard needed > 0, needed > decodedSide || needed * 2 < decodedSide else { return }
    showImage(media)
  }

  static func pixelSize(of path: String) -> CGSize? {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? CGFloat, let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else { return nil }
    // a photograph turned on its side is stored unturned
    let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
    return orientation >= 5 ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
  }

  /// How far a picture is blurred, in points on the screen; a film is not blurred.
  private(set) var blur: CGFloat = 0
  /// The longest side, in pixels, of the picture that is held: less than `decodedSide` when it is blurred.
  private(set) var heldSide = 0
  /// A blurred picture has no detail to keep, so it is decoded this many times smaller and blurred that much less:
  /// it looks the same stretched over the window, is made sooner and takes less memory. `sigma` is in screen pixels.
  static func reduction(forSigma sigma: CGFloat) -> CGFloat { min(8, max(1, sigma / 4)) }

  /// `image` blurred by `sigma` of its own pixels, its edges going on as they are and not into darkness, in sRGB.
  ///
  /// The blur Core Image made, made with Accelerate: a Gaussian, in linear light, as Core Image blurs, and within one
  /// step in 255 of its result in each colour. Core Image took about 100 MB more for as long as it worked, even for a
  /// small picture, as it set itself up; this takes a few bytes a pixel, one colour at a time.
  static func blurred(_ image: CGImage, sigma: CGFloat) -> CGImage {
    guard sigma > 0 else { return image }
    return LinearBlur.apply(image, sigma: Float(sigma)) ?? image
  }

  func show(_ media: BackgroundMedia?, blur: Double = 0) {
    let blur = CGFloat(max(0, blur))
    guard media != shown || blur != self.blur else { return }
    self.blur = blur
    shown = media
    awaitingSize = false
    decodedSide = 0
    player?.pause()
    player = nil; looper = nil
    playerLayer?.removeFromSuperlayer()
    playerLayer = nil
    imageLayer.removeAllAnimations()
    imageLayer.contents = nil
    isHidden = media == nil
    guard let media else { return }
    let url = URL(fileURLWithPath: media.path)
    switch media.kind {
    case .video:
      let queue = AVQueuePlayer()
      queue.isMuted = true
      looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
      let video = AVPlayerLayer(player: queue)
      video.videoGravity = .resizeAspectFill
      video.frame = bounds
      layer?.addSublayer(video)
      playerLayer = video
      player = queue
      queue.play()
    case .image:
      if bounds.width > 0, bounds.height > 0 { showImage(media) } else { awaitingSize = true; needsLayout = true }
    }
  }

  private func showImage(_ media: BackgroundMedia) {
    let url = URL(fileURLWithPath: media.path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
    let count = CGImageSourceGetCount(source)
    // A picture is held in memory at the size it is decoded to, not the size of its file, and more than once (as it
    // is decoded, and as it is drawn): a camera's photograph of 5760 by 3840 is 84 MB each time. It is decoded to
    // what the window needs to show it, and again when the window grows.
    let side = neededSide(for: Self.pixelSize(of: media.path) ?? .zero)
    let largest = side > 0 ? side : Int(NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3840)
    decodedSide = largest
    imageLayer.removeAllAnimations()
    // blurred: decoded smaller, then blurred by what is left of the blur at that size
    let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    let sigma = blur * scale, reduction = Self.reduction(forSigma: sigma)
    let held = max(16, Int((CGFloat(largest) / reduction).rounded(.up)))
    heldSide = held
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: held, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceShouldCache: false,
    ]
    func frame(_ index: Int) -> CGImage? {
      let sharp = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) ?? CGImageSourceCreateImageAtIndex(source, index, nil)
      return sharp.map { Self.blurred($0, sigma: sigma / reduction) }
    }
    guard count > 0, let first = frame(0) else { return }
    imageLayer.contents = first
    guard count > 1 else { return }
    // a GIF: its frames, each for as long as it asks
    var frames: [CGImage] = [], times: [Double] = [], total = 0.0
    for index in 0..<count {
      guard let frame = frame(index) else { continue }
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
      let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
      var delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
      if delay < 0.011 { delay = 0.1 }   // as browsers read a delay too short to mean it
      frames.append(frame)
      times.append(total)
      total += delay
    }
    guard frames.count > 1, total > 0 else { return }
    let animation = CAKeyframeAnimation(keyPath: "contents")
    animation.values = frames
    animation.keyTimes = times.map { NSNumber(value: $0 / total) }
    animation.calculationMode = .discrete
    animation.duration = total
    animation.repeatCount = .infinity
    animation.isRemovedOnCompletion = false
    imageLayer.add(animation, forKey: "frames")
  }
}
