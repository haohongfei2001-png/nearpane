import Foundation
import CoreGraphics

// AX reports a document's logical frame. WindowServer moves and may scale its actual
// presentation while choosing the other half of Split View. Only project the signed
// fixture's own nonce-bearing accessibility marker through this measured transformation.
enum SplitPickerGeometry {
    static func valid(_ f: CGRect) -> Bool {
        !f.isNull && !f.isInfinite && f.origin.x.isFinite && f.origin.y.isFinite &&
            f.size.width.isFinite && f.size.height.isFinite && f.size.width > 2 && f.size.height > 2
    }

    static func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
        valid(a) && valid(b) && abs(a.minX-b.minX) <= tolerance && abs(a.minY-b.minY) <= tolerance &&
            abs(a.maxX-b.maxX) <= tolerance && abs(a.maxY-b.maxY) <= tolerance
    }

    static func markerPoint(screen: CGRect, tiledAX: CGRect, tiledCG: CGRect, logical: CGRect,
                            presented: CGRect, marker: CGRect) -> CGPoint? {
        projection(screen:screen, tiledAX:tiledAX, tiledCG:tiledCG, logical:logical, presented:presented, marker:marker).point
    }

    static func projection(screen: CGRect, tiledAX: CGRect, tiledCG: CGRect, logical: CGRect,
                           presented: CGRect, marker: CGRect) -> (point: CGPoint?, boundary: String) {
        guard [screen,tiledAX,tiledCG,logical,presented,marker].allSatisfy(valid) else {return (nil,"invalidFrame")}
        guard near(tiledAX,tiledCG) else {return (nil,"sourceAXCGDisagree")}
        guard screen.insetBy(dx:-2,dy:-2).contains(tiledCG), abs(tiledCG.minX-screen.minX)<=2,
              abs(tiledCG.maxY-screen.maxY)<=2, tiledCG.height>=screen.height*0.90,
              (0.25...0.75).contains(tiledCG.width/screen.width) else {return (nil,"sourceNotLeftHalf")}
        guard screen.contains(presented), presented.minX>=tiledCG.maxX-1 else {return (nil,"targetNotInRightHalf")}
        guard logical.minX<tiledCG.maxX-2, !near(logical,presented) else {return (nil,"targetTransformUnconfirmed")}
        guard logical.insetBy(dx:1,dy:1).contains(marker) else {return (nil,"markerOutsideTarget")}
        let scaleX=presented.width/logical.width, scaleY=presented.height/logical.height
        guard (0.2...1.05).contains(scaleX), abs(scaleX-scaleY)<=0.03 else {return (nil,"targetScaleMismatch")}
        let point=CGPoint(x:presented.minX+(marker.midX-logical.minX)*scaleX,
                          y:presented.minY+(marker.midY-logical.minY)*scaleY)
        guard presented.insetBy(dx:2,dy:2).contains(point) else {return (nil,"projectedPointOutsideTarget")}
        return (point,"projected")
    }

    static func originalDivider(screen: CGRect, leftAX: CGRect, leftCG: CGRect,
                                appKitFrame: CGRect, cgFrame: CGRect) -> Bool {
        guard near(leftAX,leftCG), valid(screen), valid(appKitFrame), valid(cgFrame),
              abs(leftCG.minX-screen.minX)<=2, abs(leftCG.maxY-screen.maxY)<=2,
              screen.insetBy(dx:-2,dy:-2).contains(leftCG),
              leftCG.height>=screen.height*0.90, (0.25...0.75).contains(leftCG.width/screen.width),
              (3...30).contains(cgFrame.width), abs(cgFrame.minX-leftCG.maxX)<=2,
              abs(cgFrame.minY-leftCG.minY)<=2, abs(cgFrame.maxY-leftCG.maxY)<=2 else {return false}
        // This operation requires one physical screen. AppKit's main-screen
        // coordinates grow upwards; CG's grow downwards from the same display.
        let converted=CGRect(x:appKitFrame.minX,y:screen.maxY-appKitFrame.maxY,
                             width:appKitFrame.width,height:appKitFrame.height)
        return near(converted,cgFrame,tolerance:1)
    }

    static func uniqueDocumentMarker(exact: Int, legacy: Int, mismatched: Int,
                                     complete: Bool, requiresIdentifier: Bool) -> Bool {
        complete && (requiresIdentifier ? exact == 1 && mismatched == 0 : exact + legacy == 1)
    }

    static func mentionsDocument(_ text: String, title: String) -> Bool {
        guard !title.isEmpty, text.count<=2048, let match=text.range(of:title) else {return false}
        func boundary(_ c: Character) -> Bool {!c.isLetter && !c.isNumber && c != "_"}
        return (match.lowerBound==text.startIndex || boundary(text[text.index(before:match.lowerBound)])) &&
            (match.upperBound==text.endIndex || boundary(text[match.upperBound]))
    }

    static func presentedRoute(top: String, hit: String, enrolledSystemHit: Bool) -> String? {
        guard top == "enrolledDocumentB" else { return nil }
        switch hit {
        case "enrolledDocumentB": return "presentedMarkerHitEnrolledDocument"
        case "appleDock", "appleWindowManager", "appleMissionControl": return enrolledSystemHit ? "presentedMarkerHitSignedPicker":nil
        default: return nil
        }
    }
}

struct SplitDividerState: Decodable {
    struct Window: Decodable { let number: UInt32, index: Int, fullScreen: Bool, miniaturized: Bool }
    struct Divider: Decodable { let number: UInt32, frame: [Double] }
    struct Picker: Decodable { let unobstructed: Bool, dividers: [Divider] }
    let nonce: UUID, pid: pid_t, birth: UInt64, bundle: String, uptime: Double, applicationActive: Bool
    let windows: [Window], nativeSplitPicker: Picker
    func original(nonce: UUID, pid: pid_t, birth: UInt64, numbers: [UInt32], since: Double, now: Double) -> Divider? {
        guard self.nonce == nonce, self.pid == pid, self.birth == birth,
              bundle == "com.holdsnow.stage-engine-fixture-a", applicationActive, uptime >= since,
              (0...0.25).contains(now-uptime), nativeSplitPicker.unobstructed,
              windows.map(\.index) == [0,1], windows.map(\.number) == numbers,
              windows.map(\.fullScreen) == [true,false], windows.allSatisfy({ !$0.miniaturized }),
              nativeSplitPicker.dividers.count == 1, let divider = nativeSplitPicker.dividers.first,
              divider.number > 0, !numbers.contains(divider.number), divider.frame.count == 4 else { return nil }
        return divider
    }
}
