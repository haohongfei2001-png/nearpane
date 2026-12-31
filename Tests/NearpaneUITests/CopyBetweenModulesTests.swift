#if canImport(NearpaneVoice) && canImport(NearpaneTray)
import AppKit
import Testing
import NearpaneCore
@testable import NearpaneVoice
@testable import NearpaneTray

@MainActor struct CopyBetweenModulesTests {
    @Test func synchronousProductCopySupersedesPendingModuleCopy() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let other = NSPasteboard.withUniqueName()
        defer { other.releaseGlobally() }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let voice = VoiceArchiveCopy(board)
        let screenshot = ArchiveCopyRequest(board)
        #expect(ClipboardCopyIntent.writeText("诊断或恢复摘要", to: board))
        #expect(!screenshot.commit(png) && screenshot.superseded)
        _ = voice.finish("迟到的语音")
        #expect(board.string(forType: .string) == "诊断或恢复摘要")

        let pending = VoiceArchiveCopy(board)
        #expect(ClipboardCopyIntent.writeText("独立目标", to: other))
        #expect(pending.finish("原目标") == "已复制完整自然段")
        #expect(other.string(forType: .string) == "独立目标")

        let stale = ArchiveCopyRequest(board)
        #expect(!ClipboardCopyIntent.writeText("", to: board))
        #expect(!stale.commit(png) && stale.superseded)
        #expect(board.string(forType: .string) == "原目标")
    }

    @Test(arguments: [false, true])
    func latestGestureWinsAcrossModules(newerFinishesFirst: Bool) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        let voiceFirst = VoiceArchiveCopy(board)
        let shotLast = ArchiveCopyRequest(board)
        if newerFinishesFirst { #expect(shotLast.commit(png)) }
        #expect(voiceFirst.finish("过期") != "已复制完整自然段")
        if !newerFinishesFirst { #expect(shotLast.commit(png)) }
        #expect(board.data(forType: .png) == png)

        let shotFirst = ArchiveCopyRequest(board)
        let voiceLast = VoiceArchiveCopy(board)
        if newerFinishesFirst { #expect(voiceLast.finish("新的") == "已复制完整自然段") }
        #expect(!shotFirst.commit(png) && shotFirst.superseded)
        if !newerFinishesFirst { #expect(voiceLast.finish("新的") == "已复制完整自然段") }
        #expect(board.string(forType: .string) == "新的")

        let earlier = VoiceArchiveCopy(board)
        #expect(!ArchiveCopyRequest(board).commit(nil))
        _ = earlier.finish("过期")
        #expect(board.string(forType: .string) == "新的")
        let stale = ArchiveCopyRequest(board)
        _ = VoiceArchiveCopy(board).finish("")
        #expect(!stale.commit(png) && stale.superseded)

        let interrupted = VoiceArchiveCopy(board)
        board.clearContents()
        #expect(board.setString("外部", forType: .string))
        _ = interrupted.finish("过期")
        #expect(board.string(forType: .string) == "外部")
        let independent = NSPasteboard.withUniqueName()
        defer { independent.releaseGlobally() }
        let active = VoiceArchiveCopy(board)
        #expect(ArchiveCopyRequest(independent).commit(png))
        #expect(active.finish("新内容") == "已复制完整自然段")
    }
}
#endif
