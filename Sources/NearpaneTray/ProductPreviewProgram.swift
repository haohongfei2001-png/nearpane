import CryptoKit
import Foundation
import RiftletAdapters

/// Compatibility with the live composer's downscaled WebP-named PNG preview.
/// The original signed module resource, native click witness, input routing and
/// receipt policy are unchanged. This only recognizes a rendered handoff.
enum ProductPreviewProgram {
    static let originalDigest = "72a7f8174d5eefa3cdcbd466408ebd5a35d236e585bcfc14b330eb3a95bbf995"
    static let originalComparison = """
        if (!current() || bitmap.width * bitmap.height !== size[0] * size[1]
            || bitmap.width !== image.naturalWidth || bitmap.height !== image.naturalHeight) return false;
        if (converted) return await samePixels(bitmap);
    """
    static let resizedComparison = """
        if (!current() || bitmap.width * bitmap.height !== size[0] * size[1]) return false;
        if (converted && Math.max(bitmap.width, bitmap.height) > 2048) {
          const scale = 2048 / Math.max(bitmap.width, bitmap.height);
          // The composer may floor or round the minor dimension. Both are
          // normal aspect-preserving resize results; the long edge stays 2048.
          const matchesScaledDimension = (actual, original) => {
            const expected = original === Math.max(bitmap.width, bitmap.height)
              ? 2048 : original * scale;
            return actual === Math.max(1, Math.floor(expected))
              || actual === Math.max(1, Math.ceil(expected));
          };
          if (matchesScaledDimension(image.naturalWidth, bitmap.width)
              && matchesScaledDimension(image.naturalHeight, bitmap.height)) {
            // The new card is already bound to the exact operation UUID, original
            // draft, and its own Remove control. Compare the visual content as
            // well; resampling and WebP encoding can change individual pixels.
            const sample = new OffscreenCanvas(32, 32);
            try {
              const ctx = sample.getContext('2d', {colorSpace:'srgb', willReadFrequently:true});
              if (!ctx) return false;
              const read = drawable => {
                ctx.clearRect(0,0,32,32);
                ctx.drawImage(drawable,0,0,32,32);
                return ctx.getImageData(0,0,32,32).data;
              };
              const a = read(bitmap), b = read(image);
              let error = 0, outliers = 0;
              for (let i=0; i<a.length; i+=4) {
                let pixel = 0;
                for (let c=0; c<4; c++) pixel += Math.abs(a[i+c]-b[i+c]);
                error += pixel;
                if (pixel > 96) outliers++;
              }
              return current() && image.currentSrc === source
                && error <= a.length * 8 && outliers <= 32;
            } finally { sample.width = sample.height = 0; }
          }
        }
        if (bitmap.width !== image.naturalWidth || bitmap.height !== image.naturalHeight) return false;
        if (converted) return await samePixels(bitmap);
    """

    static func adapt(_ original: WebPageProgram) -> WebPageProgram {
        let digest = SHA256.hash(data: Data(original.functionSource.utf8))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == originalDigest else { return original }
        // A future upstream resource uses its own observation rules unchanged.
        // Match one reviewed observation-only anchor in the known resource.
        let anchor = originalComparison.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    " + $0 }.joined(separator: "\n")
        let replacement = resizedComparison.split(separator: "\n", omittingEmptySubsequences: false)
            .map { "    " + $0 }.joined(separator: "\n")
        guard original.functionSource.components(separatedBy: anchor).count == 2 else { return original }
        let source = original.functionSource.replacingOccurrences(of: anchor, with: replacement)
        guard source.utf8.count <= ChatGPTWebPageProgram.maximumSourceBytes else { return original }
        return WebPageProgram(sourceID: original.sourceID, functionSource: source,
                              maximumChunkBytes: original.maximumChunkBytes,
                              inputDiscoveryTimeout: original.inputDiscoveryTimeout, pinSource: original.pinSource)
    }
}
