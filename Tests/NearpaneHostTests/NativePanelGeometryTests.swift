#if canImport(RiftletCore) && canImport(SaytileKit)
import Foundation
import Testing
@testable import NearpaneHost

@MainActor
struct NativePanelGeometryTests {
    @Test func secondaryPanelChecksActualAdaptiveExtentAndDisplay() {
        let screen = CGRect(x: -800, y: -200, width: 800, height: 1250)
        let compact = CGRect(x: -240, y: 982, width: 240, height: 68)
        let expanded = CGRect(x: -240, y: 802, width: 240, height: 248)
        func matches(_ request: CGRect?, _ observed: CGRect) -> Bool {
            NativeAcceptanceProbe.matchesPlacement(requested: request, observed: observed, area: screen)
        }
        #expect(matches(compact, compact))
        #expect(matches(expanded, expanded.offsetBy(dx: -0.5, dy: -0.5)))
        #expect(!matches(compact, expanded))
        #expect(!matches(nil, compact))
        #expect(!matches(compact, compact.offsetBy(dx: 0, dy: -30)))
        let wrongDisplay = compact.offsetBy(dx: 800, dy: 0)
        #expect(!matches(wrongDisplay, wrongDisplay))
        let aboveMenu = compact.offsetBy(dx: 0, dy: 30)
        #expect(!matches(aboveMenu, aboveMenu))
        #expect(!matches(.zero, .zero))
    }
}
#endif
