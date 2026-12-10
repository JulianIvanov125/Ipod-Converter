#if os(macOS)
import AppKit
import ImageIO

/// Уменьшенная обложка для списка из файла картинки. Найденная в Apple Music обложка — 1200×1200;
/// раскодированной целиком она занимает ~6 МБ, а у альбома из 12 треков их было 12 копий.
/// Здесь — одна миниатюра на файл (общая для всего альбома), декодируется в фоне.
enum CoverThumb {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CGImage] = [:]

    static func load(_ file: URL, maxSide: Int = 200) async -> NSImage? {
        let key = "\(file.path)#\(maxSide)"
        let cg = await Task.detached(priority: .utility) { () -> CGImage? in
            if let c = lock.withLock({ cache[key] }) { return c }
            guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: maxSide,
                      kCGImageSourceShouldCacheImmediately: true,
                  ] as CFDictionary) else { return nil }
            lock.withLock { cache[key] = img }
            return img
        }.value
        return cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    /// Картинка ли это (без раскодирования).
    static func isImage(_ data: Data) -> Bool {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
        return CGImageSourceGetCount(src) > 0 && CGImageSourceGetType(src) != nil
    }
}
#endif
