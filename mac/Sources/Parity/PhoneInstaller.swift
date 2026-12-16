import Foundation
import SwiftUI

/// Installs the Parity Android app over USB with adb. Installs from a computer are not blocked by Play Protect,
/// unlike installs from a browser. adb and the APK are bundled in the app; a system adb is used as a fallback.
@MainActor
final class PhoneInstaller: ObservableObject {
    enum State: Equatable { case idle, working(String), done, failed(String) }
    @Published var state: State = .idle

    static var apkURL: URL? { Bundle.main.url(forResource: "Parity", withExtension: "apk") }
    static var adbURL: URL? {
        if let u = Bundle.main.url(forResource: "adb", withExtension: nil) { return u }
        let home = NSHomeDirectory()
        for p in ["/opt/homebrew/bin/adb", "/usr/local/bin/adb", home + "/Library/Android/sdk/platform-tools/adb"]
        where FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        return nil
    }
    var available: Bool { Self.apkURL != nil && Self.adbURL != nil }

    func install() {
        guard let adb = Self.adbURL, let apk = Self.apkURL else { state = .failed("The installer files are missing from this copy of Parity."); return }
        state = .working("Looking for your phone…")
        Task.detached {
            let r = Self.run(adb, ["start-server"])
            _ = r
            let devs = Self.run(adb, ["devices"]).out.split(separator: "\n").dropFirst().map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 2 }
            guard let d = devs.first else {
                await self.set(.failed("No phone found. Plug it in with a USB cable and turn on USB debugging (Settings → About phone → tap Build number 7 times → Developer options → USB debugging)."))
                return
            }
            if d[1] == "unauthorized" { await self.set(.failed("Unlock the phone and tap Allow on “Allow USB debugging?”, then try again.")); return }
            if d[1] != "device" { await self.set(.failed("The phone says “\(d[1])”. Reconnect the cable and try again.")); return }
            await self.set(.working("Installing Parity…"))
            let res = Self.run(adb, ["-s", d[0], "install", "--user", "0", "-r", apk.path])
            if res.out.contains("Success") {
                _ = Self.run(adb, ["-s", d[0], "shell", "am", "start", "-n", "com.parity.android/.MainActivity"])
                await self.set(.done)
            } else {
                let msg = res.out.split(separator: "\n").last.map(String.init) ?? "Install failed."
                await self.set(.failed(msg.contains("INSTALL_FAILED_UPDATE_INCOMPATIBLE") ? "A copy signed with a different key is on the phone. Uninstall it first." : msg))
            }
        }
    }
    private func set(_ s: State) { state = s }

    nonisolated static func run(_ exe: URL, _ args: [String]) -> (out: String, code: Int32) {
        let p = Process(); p.executableURL = exe; p.arguments = args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = pipe
        var env = ProcessInfo.processInfo.environment; env["HOME"] = NSHomeDirectory(); p.environment = env
        do { try p.run() } catch { return ("\(error.localizedDescription)", -1) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return (String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), p.terminationStatus)
    }
}

/// "Install on your phone" card. Shown while no phone is connected.
struct InstallOnPhoneCard: View {
    @StateObject private var inst = PhoneInstaller()
    var body: some View {
        if inst.available {
            VStack(alignment: .leading, spacing: 10) {
                Label("Install Parity on your phone", systemImage: "cable.connector").font(.system(size: 15, weight: .semibold))
                Text("Android may block Parity if you download the APK in a browser. Installing over USB avoids that. Plug the phone in, turn on USB debugging, and click Install.")
                    .font(.system(size: 13)).foregroundStyle(Color.pbSub).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Install over USB") { inst.install() }.buttonStyle(.pbGhostSmall)
                        .disabled({ if case .working = inst.state { return true } else { return false } }())
                    switch inst.state {
                    case .idle: EmptyView()
                    case .working(let s): HStack(spacing: 6) { ProgressView().controlSize(.small); Text(s) }.font(.system(size: 12)).foregroundStyle(Color.pbSub)
                    case .done: Label("Installed. Open Parity on the phone and scan the code.", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Color.good)
                    case .failed(let m): Text(m).font(.system(size: 12)).foregroundStyle(Color.bad).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.frame(maxWidth: 460, alignment: .leading).card()
        }
    }
}
