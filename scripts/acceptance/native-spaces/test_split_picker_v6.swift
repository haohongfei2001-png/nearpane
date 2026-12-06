import Foundation
import CoreGraphics

// No process, display or accessibility connections. V5 measured the two window frames;
// the marker below is test input. The v5 trace did not record its AX identity or hit.
@main enum Tests {
    static func main() {
        func unique(_ exact: Int, _ legacy: Int, _ mismatched: Int = 0, complete: Bool = true, strict: Bool = true) -> Bool {
            SplitPickerGeometry.uniqueDocumentMarker(exact:exact,legacy:legacy,mismatched:mismatched,
                                                     complete:complete,requiresIdentifier:strict)
        }
        precondition(unique(1,1) && !unique(2,0) && !unique(0,1) && !unique(1,0,1) && !unique(1,0,complete:false))
        precondition(unique(0,1,strict:false) && !unique(1,1,strict:false))
        let screen=CGRect(x:0,y:0,width:1470,height:956), tile=CGRect(x:0,y:33,width:733,height:923)
        let logical=CGRect(x:585,y:244,width:540,height:333), presented=CGRect(x:753,y:244,width:540,height:333)
        let marker=CGRect(x:615,y:392,width:480,height:110)
        func point(display:CGRect?=nil, left:CGRect?=nil, leftCG:CGRect?=nil, document:CGRect?=nil,
                   actual:CGRect?=nil, labelled:CGRect?=nil)->CGPoint? {
            SplitPickerGeometry.markerPoint(screen:display ?? screen,tiledAX:left ?? tile,tiledCG:leftCG ?? tile,
                logical:document ?? logical,presented:actual ?? presented,marker:labelled ?? marker)
        }
        precondition(point()==CGPoint(x:1023,y:447))
        // Same CG presentation after a uniformly scaled picker transform and display offsets.
        precondition(point(actual:.init(x:870,y:300,width:270,height:166.5))==CGPoint(x:1005,y:401.5))
        let xoff:CGFloat = -1470, yoff:CGFloat = 75
        precondition(point(display:screen.offsetBy(dx:xoff,dy:yoff),left:tile.offsetBy(dx:xoff,dy:yoff),
            leftCG:tile.offsetBy(dx:xoff,dy:yoff),document:logical.offsetBy(dx:xoff,dy:yoff),
            actual:presented.offsetBy(dx:xoff,dy:yoff),labelled:marker.offsetBy(dx:xoff,dy:yoff)) == CGPoint(x:-447,y:522))
        precondition(point(actual:logical)==nil) // ordinary side-by-side (no presentation transform)
        precondition(point(left:tile.offsetBy(dx:8,dy:0))==nil) // tiled AX disagrees with current CG
        precondition(point(left:.init(x:0,y:33,width:733,height:702),leftCG:.init(x:0,y:33,width:733,height:702))==nil)
        precondition(point(actual:presented.offsetBy(dx:-100,dy:0))==nil) // overlaps left tile
        precondition(point(actual:presented.offsetBy(dx:400,dy:0))==nil) // outside physical display
        precondition(point(actual:.init(x:753,y:244,width:380,height:333))==nil) // inconsistent projection
        precondition(point(labelled:marker.offsetBy(dx:80,dy:0))==nil) // marker not entirely in enrolled window
        precondition(point(left:.null)==nil && point(labelled:.zero)==nil)
        // Original apple-generated divider from the failed Host run and the
        // four successful isolated system picker presentations.
        let hosted=CGRect(x:0,y:0,width:1024,height:768), half=CGRect(x:0,y:0,width:510,height:768)
        let split=CGRect(x:510,y:0,width:13,height:768)
        func divider(_ owner:CGRect=split,_ actual:CGRect=split,_ left:CGRect=half)->Bool {
            SplitPickerGeometry.originalDivider(screen:hosted,leftAX:half,leftCG:left,appKitFrame:owner,cgFrame:actual)
        }
        precondition(divider() && !divider(split.offsetBy(dx:3,dy:0)) && !divider(split,split.offsetBy(dx:4,dy:0)))
        precondition(!divider(split,CGRect(x:510,y:0,width:13,height:20)) && !divider(split,split,half.offsetBy(dx:8,dy:0)))
        let originalB=CGRect(x:400,y:386,width:250,height:202), positionedB=CGRect(x:531,y:494,width:250,height:202)
        let nonceMarker=CGRect(x:413,y:435,width:224,height:42)
        func projection(_ target:CGRect)->(point:CGPoint?,boundary:String) {
            SplitPickerGeometry.projection(screen:hosted,tiledAX:half,tiledCG:half,logical:originalB,presented:target,marker:nonceMarker)
        }
        precondition(projection(positionedB).point==CGPoint(x:656,y:564))
        precondition(projection(originalB).point==nil && projection(originalB).boundary=="targetNotInRightHalf")
        let session=UUID(), numbers:[UInt32]=[52,54], fixture:pid_t=50119, birth:UInt64=1796303219711313
        let nativeDivider=SplitDividerState.Divider(number:135,frame:[510,0,13,768])
        func owner(_ fresh:Double=50, clear:Bool=true, active:Bool=true, secondFull:Bool=false,
                   mini:Bool=false, dividers:[SplitDividerState.Divider]?=nil)->SplitDividerState {
            .init(nonce:session,pid:fixture,birth:birth,bundle:"com.holdsnow.stage-engine-fixture-a",uptime:fresh,
                applicationActive:active,windows:[.init(number:52,index:0,fullScreen:true,miniaturized:false),
                .init(number:54,index:1,fullScreen:secondFull,miniaturized:mini)],
                nativeSplitPicker:.init(unobstructed:clear,dividers:dividers ?? [nativeDivider]))
        }
        func accepts(_ state:SplitDividerState, _ wanted:UUID?=nil, pid:pid_t?=nil, born:UInt64?=nil,
                     targets:[UInt32]?=nil, since:Double=49)->Bool {
            state.original(nonce:wanted ?? session,pid:pid ?? fixture,birth:born ?? birth,numbers:targets ?? numbers,
                           since:since,now:50.1)?.number==135
        }
        precondition(accepts(owner()) && !accepts(owner(),UUID()) && !accepts(owner(),pid:88) && !accepts(owner(),born:birth+1))
        precondition(!accepts(owner(),targets:[52,55]) && !accepts(owner(),since:50.05))
        precondition(!accepts(owner(49)) && !accepts(owner(51)) && !accepts(owner(clear:false)) && !accepts(owner(active:false)))
        precondition(!accepts(owner(secondFull:true)) && !accepts(owner(mini:true)) && !accepts(owner(dividers:[])))
        precondition(!accepts(owner(dividers:[nativeDivider,nativeDivider])) && !accepts(owner(dividers:[.init(number:52,frame:[510,0,13,768])])))
        let title="Nearpane Split 37c620b1-07c5-4c06-9c92-f7598ac625f6 B"
        precondition(SplitPickerGeometry.mentionsDocument(title,title:title))
        precondition(SplitPickerGeometry.mentionsDocument(title+" — Split Notes",title:title))
        for other in [title+"2","prefix"+title,title+"_changed",String(title.dropLast())+"A","the nonce is elsewhere"] {
            precondition(!SplitPickerGeometry.mentionsDocument(other,title:title))
        }
        for known in ["enrolledDocumentB","appleDock","appleWindowManager","appleMissionControl"] {
            precondition(SplitPickerGeometry.presentedRoute(top:"enrolledDocumentB",hit:known,enrolledSystemHit:true) != nil)
            for top in ["appleDock","appleWindowManager","otherFixtureSurface","otherSurface","unresolved","noSurface"] {
                precondition(SplitPickerGeometry.presentedRoute(top:top,hit:known,enrolledSystemHit:true)==nil)
            }
        }
        precondition(SplitPickerGeometry.presentedRoute(top:"enrolledDocumentB",hit:"appleDock",enrolledSystemHit:false)==nil)
        precondition(SplitPickerGeometry.presentedRoute(top:"enrolledDocumentB",hit:"enrolledDocumentB",enrolledSystemHit:false) != nil)
        for hit in ["otherOwner","otherFixtureElement","unresolved","appleWindowServer","appleControlCenter"] {
            precondition(SplitPickerGeometry.presentedRoute(top:"enrolledDocumentB",hit:hit,enrolledSystemHit:true)==nil)
        }
    }
}
