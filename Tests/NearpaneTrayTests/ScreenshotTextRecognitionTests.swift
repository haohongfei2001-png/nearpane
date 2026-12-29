import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import NearpaneTray

@Suite(.serialized) struct ScreenshotTextRecognitionTests {
    @Test func recognizesTwoLinesFromSyntheticOriginal() async throws {
        let image = try Self.fixture(["INVOICE 4287", "Nearpane LOCAL TEXT"])
        let result = await ScreenshotTextRecognition.shared.recognize(image)
        guard case .text(let value) = result else {
            Issue.record("Expected recognised text, got \(result)")
            return
        }
        #expect(value.contains("INVOICE 4287"))
        #expect(value.localizedCaseInsensitiveContains("Nearpane LOCAL TEXT"))
        #expect(value.contains("\n"))
    }

    @Test func recognizesChineseAndLatinFromSyntheticOriginal() async throws {
        let image = try Self.fixture(["截图文字 4287", "本机识别 ABC"], font: "PingFangSC-Regular")
        let result = await ScreenshotTextRecognition.shared.recognize(image)
        guard case .text(let value) = result else {
            Issue.record("Expected multilingual text, got \(result)")
            return
        }
        #expect(value.contains("截图文字"))
        #expect(value.contains("4287"))
        #expect(value.contains("本机识别"))
        #expect(value.contains("ABC"))
    }

    @Test func emptyLiveTextIsCheckedAgainstTheSamePixelsWithoutChangingOtherResults() throws {
        let png = try Self.fixture(["截图文字 4287", "本机识别 ABC"], font: "PingFangSC-Regular")
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let worker = ScreenshotTextRecognition.shared
        let result = worker.confirmEmpty(.noText, image: image, orientation: .up)
        guard case .text(let text) = result else {
            Issue.record("Accurate recognition failed after an empty transcript: \(result)")
            return
        }
        #expect(text.contains("截图文字") && text.contains("4287") && text.contains("\n"))
        #expect(text.contains("本机识别") && text.contains("ABC"))
        for existing in [ScreenshotTextRecognition.Result.cancelled, .unavailable, .text("原始识别结果")] {
            #expect(worker.confirmEmpty(existing, image: image, orientation: .up) == existing)
        }
    }

    @Test func blankAndMalformedOriginalsAreDistinct() async throws {
        let worker = ScreenshotTextRecognition.shared
        let blank = try Self.fixture([])
        #expect(await worker.recognize(blank) == .noText)
        #expect(await worker.recognize(Data([0, 1, 2, 3])) == .unavailable)
        #expect(await worker.recognize(Data(blank.prefix(blank.count / 2))) == .unavailable)
    }

    @Test func cancelledRequestDoesNotRecognizeOrPublishAnything() async throws {
        let image = try Self.fixture(["CANCELLED"])
        let gate = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in gate.stream {}
            return await ScreenshotTextRecognition.shared.recognize(image)
        }
        task.cancel()
        gate.continuation.finish()
        #expect(await task.value == .cancelled)
    }

    @Test func interruptedAnalysisGetsOneFreshReadWithoutPublishingAnOldResult() async {
        let worker = ScreenshotTextRecognition.shared
        var calls = 0
        let result = await worker.analyzeText {
            calls += 1
            if calls == 1 { throw CocoaError(.xpcConnectionInterrupted) }
            return "中文 123"
        }
        #expect(result == .text("中文 123"))
        #expect(calls == 2)
        calls = 0
        let repeated = await worker.analyzeText {
            calls += 1
            throw CocoaError(.xpcConnectionInterrupted)
        }
        #expect(repeated == .unavailable)
        #expect(calls == 2)
    }

    @Test func onlyConnectionFailuresGetOneFreshRead() async {
        let worker = ScreenshotTextRecognition.shared
        var attempts = 0
        let recovered = await worker.analyzeText {
            attempts += 1
            if attempts == 1 { throw NSError(domain: NSCocoaErrorDomain, code: 4099) }
            return "第一行\n第二行"
        }
        #expect(recovered == .text("第一行\n第二行"))
        #expect(attempts == 2)
        attempts = 0
        let unavailable = await worker.analyzeText {
            attempts += 1
            throw CocoaError(.xpcConnectionInvalid)
        }
        #expect(unavailable == .unavailable)
        #expect(attempts == 2)
        attempts = 0
        let unrelated = await worker.analyzeText {
            attempts += 1
            throw NSError(domain: NSURLErrorDomain, code: 4099)
        }
        #expect(unrelated == .unavailable)
        #expect(attempts == 1)
        attempts = 0
        let blank = await worker.analyzeText {
            attempts += 1
            return "  \n"
        }
        #expect(blank == .noText)
        #expect(attempts == 1)
    }

    @Test func cancellationWhileTheConnectionFailsStopsRecovery() async {
        let job = Task {
            var attempts = 0
            let result = await ScreenshotTextRecognition.shared.analyzeText {
                attempts += 1
                withUnsafeCurrentTask { $0?.cancel() }
                throw CocoaError(.xpcConnectionInvalid)
            }
            return (result, attempts)
        }
        let (result, attempts) = await job.value
        #expect(result == .cancelled)
        #expect(attempts == 1)
    }

    static func fixture(_ lines: [String], font: String = "Helvetica") throws -> Data {
        let canvas = try #require(CGContext(data: nil, width: 1000, height: 320,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        canvas.setFillColor(CGColor(gray: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: 1000, height: 320))
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, 48, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        for (index, line) in lines.enumerated() {
            canvas.textPosition = CGPoint(x: 52, y: 220 - index * 74)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes)), canvas)
        }
        let bitmap = try #require(canvas.makeImage())
        let bytes = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, bitmap, nil)
        try #require(CGImageDestinationFinalize(destination))
        return bytes as Data
    }
}
