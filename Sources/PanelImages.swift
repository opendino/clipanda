import AppKit
import ImageIO

/// Görselleri ana iş parçacığı dışında küçülterek çözer. İptal edilen istek hiçbir zaman teslim edilmez
/// (iptal de teslim de ana iş parçacığında denetlenir).
@MainActor
final class ImageLoader {
    typealias Decoder = @Sendable (URL, Int) -> CGImage?

    /// Testlerde yavaş/sahte çözücü verilebilir.
    var decode: Decoder = { ImageLoader.downscaled($0, $1) }
    private(set) var pending = 0
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "clipanda.thumbnails"
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .userInitiated
        return q
    }()

    @discardableResult
    func load(_ url: URL, maxPixel: Int, priority: Operation.QueuePriority = .normal,
              done: @escaping @MainActor @Sendable (CGImage?) -> Void) -> Operation {
        let operation = BlockOperation()
        let decode = self.decode
        operation.queuePriority = priority
        operation.addExecutionBlock { [weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let image = autoreleasepool { decode(url, maxPixel) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard !operation.isCancelled else { return }
                    done(image)
                }
            }
        }
        pending += 1
        // İptal edilip hiç çalışmayan istek de sayaçtan düşer.
        operation.completionBlock = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.pending -= 1 } }
        }
        queue.addOperation(operation)
        return operation
    }

    func cancelAll() { queue.cancelAllOperations() }

    /// Yalnızca küçültülmüş bir kopya çözülür; tam görsel belleğe alınmaz.
    nonisolated static func downscaled(_ url: URL, _ maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
