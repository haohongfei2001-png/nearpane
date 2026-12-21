import SwiftUI
import Charts
import LocalAuthentication
import AppKit

struct Row: Codable, Sendable {
    let kind: String
    let label, a, b, c: Int
}

struct Report: Sendable {
    let days, versions, retention: [Row]
    let active: Row
    let total: Int
    let features: [Int]
    var today: Row { days.last! }

    init?(_ rows: [Row]) {
        func part(_ k: String) -> [Row] {
            rows.filter { $0.kind == k }.sorted { $0.label < $1.label }
        }
        days = part("day")
        versions = part("build").reversed()
        retention = part("retention")
        let f = part("features")
        guard let latest = days.last, days.count == 30, Set(days.map(\.label)).count == 30,
              part("active").count == 1, let weekly = part("active").first,
              latest.label == weekly.label, part("total").count == 1, let sum = part("total").first,
              f.map(\.label) == [1,2], retention.map(\.label) == [1,7,30],
              rows.count == 37 + versions.count,
              rows.allSatisfy({ $0.a >= 0 && $0.b >= 0 && $0.c >= 0 }) else { return nil }
        active = weekly
        total = sum.a
        features = [f[0].a, f[0].b, f[0].c, f[1].a, f[1].b]
    }
    static func example() -> Report {
        let t = Int((Date().timeIntervalSince1970 + 28800)/86400)
        let days = (0..<30).map { i -> Row in
            let a = 34 + i * 3 + [3,9,16,1,6,-3,-9][i % 7]
            return Row(kind:"day", label:t - 29 + i, a:a, b:a * 2 / 3, c:3 + i % 6)
        }
        return Report(days + [
            Row(kind:"active",label:t,a:129,b:206,c:83), Row(kind:"total",label:0,a:314,b:0,c:0),
            Row(kind:"features",label:1,a:157,b:113,c:58), Row(kind:"features",label:2,a:37,b:46,c:0),
            Row(kind:"retention",label:1,a:150,b:81,c:0), Row(kind:"retention",label:7,a:131,b:47,c:0),
            Row(kind:"retention",label:30,a:85,b:22,c:0), Row(kind:"build",label:140,a:248,b:0,c:0)
        ])!
    }
}

@MainActor final class Owner: ObservableObject {
    @Published var report: Report?
    @Published var busy = false
    @Published var message = ""
    @Published var demo = false
    @Published var updated = Date()
    private var auth: LAContext?
    private var generation = 0
    let resources = Bundle.main.resourceURL!
    var ready: Bool {
        FileManager.default.fileExists(atPath: resources.appendingPathComponent("wrangler.production.json").path)
    }
    func lock() {
        generation += 1
        auth?.invalidate()
        auth = nil
        report = nil
        busy = false
        message = ""
        demo = false
    }
    func example() {
        lock()
        demo = true
        report = .example()
    }
    func open() {
        guard ready, !busy, Bundle.main.object(forInfoDictionaryKey:"OwnerUID") as? Int == Int(getuid()) else { return }
        lock()
        let current = generation
        busy = true
        let context = LAContext()
        auth = context
        Task {
            do {
                guard try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                       localizedReason:"查看 Nearpane 的汇总使用统计"),
                      generation == current, NSApp.isActive else { throw CancellationError() }
                auth = nil
                let result = await Self.query(resources)
                guard generation == current, NSApp.isActive else { return }
                busy = false
                updated = Date()
                report = result
                if result == nil { message = "读取失败。请检查网络和 Cloudflare 授权。" }
            } catch {
                if generation == current { lock(); message = "已锁定，可重新验证。" }
            }
        }
    }
    nonisolated static func query(_ folder: URL) async -> Report? {
        await Task.detached(priority:.utility) { () -> Report? in
            let task = Process(), pipe = Pipe()
            task.executableURL = URL(fileURLWithPath:"/usr/bin/python3")
            task.arguments = ["-I","-B",folder.appendingPathComponent("owner-query.py").path]
            task.currentDirectoryURL = folder
            task.environment = ["HOME":NSHomeDirectory(), "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                                "WRANGLER_SEND_METRICS":"false"]
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            task.standardInput = FileHandle.nullDevice
            do {
                try task.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                guard task.terminationStatus == 0 else { return nil }
                return Report(try JSONDecoder().decode([Row].self, from:data))
            } catch { return nil }
        }.value
    }
}

struct Overview: View {
    let r: Report
    let emerald = Color(red:0.08,green:0.60,blue:0.49)
    let indigo = Color(red:0.42,green:0.47,blue:0.90)
    func metric(_ name: String, _ value: Int) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(name).foregroundStyle(.secondary).font(.callout)
            Text(value.formatted()).font(.system(size:29,weight:.medium,design:.rounded)).monospacedDigit()
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    func date(_ d: Int) -> String {
        var cal = Calendar(identifier:.gregorian)
        cal.timeZone = TimeZone(secondsFromGMT:0)!
        let parts = cal.dateComponents([.month,.day], from:Date(timeIntervalSince1970:Double(d)*86400))
        return "\(parts.month!)/\(parts.day!)"
    }
    var curve: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("近 30 日").font(.headline)
                Spacer()
                Text("●  运行").foregroundStyle(indigo)
                Text("●  主动使用").foregroundStyle(emerald)
                Text("今日新增  \(r.today.c)").padding(.leading,12)
            }
            Chart(r.days,id:\.label) { d in
                LineMark(x:.value("日期",d.label),y:.value("运行",d.a),series:.value("类型","运行"))
                    .foregroundStyle(indigo)
                LineMark(x:.value("日期",d.label),y:.value("主动使用",d.b),series:.value("类型","活跃"))
                    .foregroundStyle(emerald)
            }
            .chartYScale(domain:0...max(2,r.days.map(\.a).max() ?? 2))
            .chartXScale(domain:(r.today.label-29)...r.today.label, range:.plotDimension(startPadding:18,endPadding:18))
            .chartXAxis {
                AxisMarks(values:[29,23,17,11,5,0].map { r.today.label - $0 }) { v in
                    AxisValueLabel(anchor:.center) { if let d = v.as(Int.self) { Text(date(d)) } }
                }
            }.frame(height:160)
        }.card()
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:14) {
                metric("累计参与",r.total)
                metric("今日运行",r.today.a)
                metric("今日活跃",r.today.b)
                metric("7 日活跃",r.active.a)
                metric("30 日活跃",r.active.b)
                metric("周内活跃 ≥ 3 天",r.active.c)
            }.card()
            curve
            HStack(alignment:.top,spacing:14) {
                VStack(alignment:.leading,spacing:11) {
                    Text("功能使用 · 近 30 日").font(.headline)
                    ForEach(0..<5,id:\.self) { i in
                        HStack {
                            Text(["截图","记事本","待办","音乐","dot"][i]).frame(width:56,alignment:.leading)
                            GeometryReader { geo in
                                Capsule().fill(.quaternary).overlay(alignment:.leading) {
                                    Capsule().fill(emerald).frame(width:geo.size.width * min(1,CGFloat(r.features[i]) / CGFloat(max(1,r.active.b))))
                                }
                            }.frame(height:7)
                            Text(r.features[i].formatted()).frame(minWidth:44,alignment:.trailing)
                        }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).card()
                VStack(alignment:.leading,spacing:11) {
                    Text("留存 · 最近 30 批已到期样本").font(.headline)
                    ForEach(r.retention,id:\.label) { d in
                        HStack {
                            Text("第 \(d.label) 天")
                            Spacer()
                            Text("\(d.b) / \(d.a)").foregroundStyle(.secondary)
                            Text(d.a > 0 ? (Double(d.b)/Double(d.a)).formatted(.percent.precision(.fractionLength(1))) : "—")
                                .frame(width:70,alignment:.trailing)
                        }
                    }
                    Divider()
                    Text("最近运行版本 · 30 日").font(.headline)
                    ForEach(r.versions,id:\.label) { v in
                        HStack { Text("Build \(String(v.label))"); Spacer(); Text(v.a.formatted()) }
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).card()
            }
            Text("仅统计自愿参与的安装，按北京时间去重。主动使用包含进入功能或执行操作。留存按首次参与后的指定日计算。\n每天最多发送一次，近 7 日可能补录。重置标识会重复计入，未参与或离线会漏计。")
                .font(.callout).foregroundStyle(.secondary).lineSpacing(3)
        }.monospacedDigit()
    }
}

extension View {
    func card() -> some View {
        padding(18).background(Color(nsColor:.controlBackgroundColor), in: RoundedRectangle(cornerRadius:16))
    }
}

struct OwnerView: View {
    @ObservedObject var owner: Owner
    var body: some View {
        VStack(spacing:16) {
            HStack {
                Image(systemName:"chart.xyaxis.line").font(.title2).foregroundStyle(.teal)
                Text("Nearpane").font(.system(size:21,weight:.bold,design:.rounded))
                Text("使用统计").font(.title3).foregroundStyle(.secondary)
                Spacer()
                if owner.demo {
                    Text("演示 · 全部为模拟数据").font(.headline).foregroundStyle(.orange)
                    Button("退出演示") { owner.lock() }
                } else if owner.report != nil {
                    Text(owner.updated,style:.time).foregroundStyle(.secondary)
                    Button("刷新") { owner.open() }
                    Button("锁定") { owner.lock() }
                } else { Label("仅限所有者",systemImage:"lock") }
            }
            if let report = owner.report {
                ScrollView { Overview(r:report) }
            } else {
                Spacer()
                Image(systemName:owner.ready ? "touchid" : "icloud.slash").font(.system(size:42)).foregroundStyle(.secondary)
                Text(owner.ready ? "验证身份后查看统计" : "尚未连接 Cloudflare").font(.title2.bold())
                Text(owner.ready ? owner.message : "正式统计尚未启用。你可以先用模拟数据查看报表。").foregroundStyle(.secondary)
                HStack {
                    Button("查看演示") { owner.example() }
                    if owner.ready {
                        Button("验证身份") { owner.open() }.buttonStyle(.borderedProminent).disabled(owner.busy)
                    }
                }
                Spacer()
            }
        }.padding(24).frame(minWidth:860,minHeight:640)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)) { _ in
            if !owner.demo && !owner.busy { owner.lock() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.sessionDidResignActiveNotification)) { _ in
            owner.lock()
        }
    }
}

#if OWNER_TEST
@main struct Smoke {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let raw = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let rows = try JSONDecoder().decode([Row].self,from:raw)
        let report = Report(rows)!
        precondition(report.today.a == 2 && report.today.b == 1 && report.total == 2)
        precondition(Report(Array(rows.dropFirst())) == nil)
        let state = Owner()
        state.example()
        precondition(state.demo && state.report != nil)
        state.lock()
        precondition(state.report == nil && !state.demo)
        let renderer = ImageRenderer(content:Overview(r:report).padding().frame(width:920).background(Color.white).environment(\.colorScheme,.light))
        let bitmap = NSBitmapImageRep(cgImage:renderer.cgImage!)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        print("PASS aggregate decoding, demo boundary, lock and native chart render",bitmap.pixelsWide,bitmap.pixelsHigh)
    }
}
#else
@main struct OwnerApp: App {
    @StateObject var owner = Owner()
    var body: some Scene {
        Window("Nearpane 统计",id:"overview") { OwnerView(owner:owner).onDisappear { owner.lock() } }
        .defaultSize(width:960,height:780)
    }
}
#endif
