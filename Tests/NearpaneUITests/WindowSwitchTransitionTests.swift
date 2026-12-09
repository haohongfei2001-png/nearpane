import AppKit
import Metal
import QuartzCore
import Testing
@testable import NearpaneUI

@MainActor struct WindowSwitchTransitionTests {
    typealias Surface = WindowSwitchScene.Surface
    let screen = CGRect(x: -1200, y: 100, width: 1200, height: 800)
    let a = Surface(number: 17, pid: 101, frame: CGRect(x: -1000, y: 180, width: 520, height: 400))
    let b = Surface(number: 21, pid: 101, frame: CGRect(x: -750, y: 230, width: 350, height: 550))
    let c = Surface(number: 33, pid: 290, frame: CGRect(x: -550, y: 450, width: 200, height: 250))

    @Test func onlyTheActualOverlapLeavesTheOldWindow() throws {
        let patch = try #require(WindowSwitchScene.patch(source: a, target: b, on: screen, stack: [a, c, b]))
        #expect(patch.donor == a)
        #expect(patch.bounds == CGRect(x: -750, y: 230, width: 270, height: 350))
        #expect(WindowSwitchScene.patch(source: a, target: a, on: screen, stack: [a, b]) == nil)
        #expect(WindowSwitchScene.patch(source: a, target: b, on: screen, stack: [c, a, b]) == nil)
        #expect(WindowSwitchScene.patch(source: a, target: b, on: screen, stack: [a]) == nil)
        #expect(WindowSwitchScene.patch(source: a, target: b, on: screen.offsetBy(dx: 600, dy: 0), stack: [a, b]) == nil)
    }

    @Test func anUnobscuredSideBySideWindowDissolvesItsOwnInactiveAppearance() throws {
        let right = Surface(number: 19, pid: 102, frame: .init(x: -480, y: 180, width: 460, height: 400))
        let patch = try #require(WindowSwitchScene.patch(source: a, target: right, on: screen, stack: [a, right, c]))
        #expect(patch.donor == right && patch.bounds == right.frame)
        #expect(WindowSwitchScene.patch(source: a, target: right, on: screen, stack: [a, c, right]) == nil)
    }

    @Test func exactStackAndOwnerMustAgreeBeforeRevealingTheLiveSurface() throws {
        let otherApp = Surface(number: b.number, pid: 205, frame: b.frame)
        let patch = try #require(WindowSwitchScene.patch(source: a, target: otherApp, on: screen, stack: [a, otherApp]))
        func state(_ stack: [Surface], _ pid: pid_t?) -> WindowSwitchScene.Order {
            WindowSwitchScene.order(source: a, target: otherApp, patch: patch, display: screen, stack: stack, frontPID: pid)
        }
        #expect(state([a, otherApp], a.pid) == .original)
        #expect(state([a, otherApp], otherApp.pid) == .selecting)
        #expect(state([otherApp, a], a.pid) == .selecting)
        #expect(state([otherApp, a], otherApp.pid) == .selected)
        #expect(state([c, otherApp, a], c.pid) == .changed)
        #expect(state([otherApp], otherApp.pid) == .changed)
        #expect(state([otherApp, a], nil) == .changed)
        let reused = Surface(number: otherApp.number, pid: 999, frame: otherApp.frame)
        #expect(state([reused, a], reused.pid) == .changed)
        let moved = Surface(number: otherApp.number, pid: otherApp.pid, frame: otherApp.frame.offsetBy(dx: 4, dy: 0))
        #expect(state([moved, a], moved.pid) == .changed)
    }

    @Test func theCoverCannotActivateOrJoinAnotherSpace() throws {
        let ctx = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let panel = WindowSwitchCover(frame: .init(x: 40, y: 50, width: 20, height: 15), image: try #require(ctx.makeImage()))
        defer { panel.discard() }
        #expect(!panel.isVisible && !panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents)
        #expect(panel.styleMask.contains(.nonactivatingPanel) && !panel.isOpaque)
        #expect(!panel.collectionBehavior.contains(.canJoinAllSpaces) && !panel.collectionBehavior.contains(.moveToActiveSpace))
        #expect(panel.level.rawValue > NSWindow.Level.normal.rawValue && panel.level.rawValue < NSWindow.Level.floating.rawValue)
    }

    // CARenderer samples the actual production layer animation on the GPU. The two
    // solid surfaces are fixtures. This does not measure the installed WindowServer.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func isolatedCompositorBlendsWithoutBlackOrOldFrameReturn() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let size = 64, frame = CGRect(x: 0, y: 0, width: size, height: size)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: size, height: size, mipmapped: false)
        descriptor.usage = [.shaderRead, .renderTarget, .shaderWrite]
        // Shared textures are an Apple-GPU facility. Keep the render target on
        // the GPU and copy its actual pixels into a CPU-readable buffer on both
        // Intel and Apple silicon; an empty command buffer is not that copy.
        descriptor.storageMode = .private
        let texture = try #require(device.makeTexture(descriptor: descriptor))
        let bytesPerRow = size * 4
        let readback = try #require(device.makeBuffer(length: bytesPerRow * size, options: .storageModeShared))
        let queue = try #require(device.makeCommandQueue())
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        let root = CALayer(), cover = CALayer()
        root.frame = frame; root.backgroundColor = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        cover.frame = CGRect(x: 8, y: 8, width: 48, height: 48)
        cover.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        root.addSublayer(cover)
        renderer.layer = root; renderer.bounds = frame
        let start = CACurrentMediaTime() + 0.05
        WindowSwitchCover.dissolve(cover, beginningAt: start)
        CATransaction.flush()
        print("WindowSwitch CARenderer device=\(device.name), unifiedMemory=\(device.hasUnifiedMemory), textureStorageMode=\(texture.storageMode.rawValue), readback=GPU-blit/shared-buffer")
        var samples = [[Int]](), outsideSamples = [[Int]]()
        for i in 0...12 {
            renderer.beginFrame(atTime: start + Double(i) / 60, timeStamp: nil)
            renderer.addUpdate(frame); renderer.render(); renderer.endFrame()
            let fence = try #require(queue.makeCommandBuffer())
            let blit = try #require(fence.makeBlitCommandEncoder())
            blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOriginMake(0, 0, 0),
                sourceSize: MTLSizeMake(size, size, 1), to: readback, destinationOffset: 0,
                destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * size)
            blit.endEncoding()
            fence.commit(); fence.waitUntilCompleted()
            try #require(fence.status == .completed,
                "GPU readback failed on \(device.name): \(String(describing: fence.error))")
            let pixels = readback.contents().assumingMemoryBound(to: UInt8.self)
            func rgb(_ x: Int, _ y: Int) -> [Int] {
                let offset = y * bytesPerRow + x * 4
                return [Int(pixels[offset + 2]), Int(pixels[offset + 1]), Int(pixels[offset])]
            }
            samples.append(rgb(32, 32))
            let outside = rgb(2, 2)
            outsideSamples.append(outside)
            #expect(outside == [0, 0, 255])
        }
        #expect(samples.first == [255, 0, 0] && samples.last == [0, 0, 255])
        #expect(Set(samples).count >= 7)
        #expect(samples.allSatisfy { $0[0] + $0[2] >= 240 && $0[1] <= 2 })
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0[0] >= $1[0] && $0[2] <= $1[2] })
        let passed = outsideSamples.allSatisfy { $0 == [0, 0, 255] } &&
            samples.first == [255, 0, 0] && samples.last == [0, 0, 255] && Set(samples).count >= 7 &&
            samples.allSatisfy { $0[0] + $0[2] >= 240 && $0[1] <= 2 } &&
            zip(samples, samples.dropFirst()).allSatisfy { $0[0] >= $1[0] && $0[2] <= $1[2] }
        let data = try JSONSerialization.data(withJSONObject: ["scope": "isolated CARenderer, synthetic surfaces",
            "status": passed ? "PASS" : "FAIL", "metalDevice": device.name,
            "unifiedMemory": device.hasUnifiedMemory, "textureStorageMode": texture.storageMode.rawValue,
            "readback": "same-queue GPU blit to shared MTLBuffer; completed before CPU access",
            "sampleStepHz": 60, "durationSeconds": WindowSwitchCover.duration, "centerSRGB": samples,
            "outsidePatchSRGB": outsideSamples.first ?? [], "outsidePatchSamplesSRGB": outsideSamples],
            options: [.prettyPrinted, .sortedKeys])
        if let path = ProcessInfo.processInfo.environment["NEARPANE_SWITCH_RGBA_RECEIPT"] {
            try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        if let path = ProcessInfo.processInfo.environment["NEARPANE_VISUAL_V2_SAMPLE_DIR"] {
            let output = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try data.write(to: output.appendingPathComponent("window-switch-compositor.json"), options: .atomic)
            if !passed {
                let bytes = Data(bytes: readback.contents(), count: bytesPerRow * size)
                let provider = try #require(CGDataProvider(data: bytes as CFData))
                let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                let format = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
                let image = try #require(CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: format, provider: provider,
                    decode: nil, shouldInterpolate: false, intent: .defaultIntent))
                let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                try png.write(to: output.appendingPathComponent("window-switch-compositor-last-frame.png"), options: .atomic)
            }
        }
    }
}
