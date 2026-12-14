import Foundation

struct CodexQuotaWindow: Codable {
    let used_percent: Double
    let window_minutes: Int
    let resets_at: Double
    var remaining: Double {max(0,min(100,100-used_percent))}
    var label: String {window_minutes == 10080 ? "Weekly quota" : window_minutes == 1440 ? "Daily quota" : window_minutes % 60 == 0 ? "\(window_minutes/60)-hour quota" : "\(window_minutes)-minute quota"}
    var percent: String {String(format:"%.0f%%",remaining)}
}
struct CodexQuotaSnapshot: Codable {
    let read_at: Double
    let windows: [CodexQuotaWindow]
    static func parse(_ data: Data) -> CodexQuotaSnapshot? {
        guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any],object["ok"] as? Bool == true,
              let snapshot=try? JSONDecoder().decode(Self.self,from:data),snapshot.read_at.isFinite,snapshot.read_at>0,
              !snapshot.windows.isEmpty,snapshot.windows.count<=4,
              snapshot.windows.allSatisfy({$0.used_percent.isFinite && (0...100).contains($0.used_percent) && $0.window_minutes>0 && $0.resets_at.isFinite && $0.resets_at>0}) else{return nil}
        return snapshot
    }
    func stale(now: Date=Date()) -> Bool {now.timeIntervalSince1970-read_at > 900 || read_at>now.timeIntervalSince1970+60 || windows.contains(where:{$0.resets_at <= now.timeIntervalSince1970})}
    var summary: String {windows.first?.percent ?? "—"}
    func detail(now: Date=Date()) -> String {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.timeZone = .autoupdatingCurrent;formatter.dateFormat="MM-dd HH:mm"
        var rows=windows.map{"\($0.label): \($0.percent) remaining · \(String(format:"%.0f%%",$0.used_percent)) used\nResets: \(formatter.string(from:Date(timeIntervalSince1970:$0.resets_at)))"}
        if windows.count==1 {rows.append("Secondary quota window: Unavailable")}
        rows.append(stale(now:now) ? "Last reading expired" : "Updated \(max(0,Int(now.timeIntervalSince1970-read_at)))s ago · Codex app-server")
        return rows.joined(separator:"\n\n")
    }
}
final class CodexQuotaReader {
    private(set) var snapshot: CodexQuotaSnapshot?
    private(set) var reading=false
    private(set) var error: String?
    private var lastAttempt=Date.distantPast
    var didUpdate: (() -> Void)?
    var summary: String {if !DeviceConfig.codexQuotaEnabled {return "Disabled"};return (snapshot?.summary ?? "—")+(snapshot?.stale() == true ? "*" : "")}
    var detail: String {
        if !DeviceConfig.codexQuotaEnabled {return "Optional Codex quota module is off by default.\nSet codex_quota_enabled to true in config.json and relaunch."}
        if let snapshot=snapshot {return snapshot.detail()+(error == nil ? "" : "\n\nLast refresh failed; showing previous reading")}
        return reading ? "Reading account quota…" : "Quota unavailable. Ensure Codex is signed in.\n"+(error ?? "Not read yet")
    }
    func refresh(force: Bool=false) {
        guard DeviceConfig.codexQuotaEnabled, !reading,Date().timeIntervalSince(lastAttempt) >= (force ? 10 : 300) else{return}
        lastAttempt=Date();reading=true;didUpdate?()
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let process=Process();process.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
            let script=Bundle.main.resourceURL?.appendingPathComponent("codex-quota.py")
            process.arguments=[script?.path ?? ""]
            let pipe=Pipe();process.standardOutput=pipe;process.standardError=FileHandle.nullDevice
            var result: CodexQuotaSnapshot?,failure: String?
            do {
                try process.run()
                DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+20){if process.isRunning {process.terminate()}}
                let bytes=pipe.fileHandleForReading.readDataToEndOfFile();process.waitUntilExit()
                if bytes.count <= 16384,process.terminationStatus==0 {result=CodexQuotaSnapshot.parse(bytes)}
                if result==nil {failure="Read failed; retry from the Quota pane"}
            } catch {failure="Codex quota reader unavailable"}
            DispatchQueue.main.async { [weak self] in
                guard let self=self else{return};self.reading=false;self.error=failure;if let result=result {self.snapshot=result};self.didUpdate?()
            }
        }
    }
}
