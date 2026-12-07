import Foundation

// Prog 헬퍼 도구: root로 도는 launchd 데몬(SMAppService). 서명이 확인된 Prog 앱만 붙을 수 있고,
// HelperCommandPolicy가 허용한 프록시 설정 명령만 실행한다. 연결이 모두 끊기고 30초가 지나면 끝난다
// (다음 요청 때 launchd가 다시 띄우므로 앱을 업데이트하면 새 헬퍼가 쓰인다).

final class HelperService: NSObject, ProgHelperProtocol {
    func runNetworksetup(_ commands: [[String]], reply: @escaping @Sendable (String?) -> Void) {
        guard HelperCommandPolicy.allowsNetworksetup(commands) else { return reply("헬퍼가 허용하지 않는 networksetup 명령입니다") }
        for c in commands {
            let r = run("/usr/sbin/networksetup", c)
            if r.status != 0 { return reply(r.output.isEmpty ? "networksetup \(c[0]) 실패 (\(r.status))" : r.output) }
        }
        reply(nil)
    }

    func runScutil(_ script: String, reply: @escaping @Sendable (String?) -> Void) {
        guard HelperCommandPolicy.allowsScutil(script) else { return reply("헬퍼가 허용하지 않는 scutil 스크립트입니다") }
        let r = run("/usr/sbin/scutil", [], stdin: script + "\n")
        reply(r.status == 0 ? nil : (r.output.isEmpty ? "scutil 실패 (\(r.status))" : r.output))
    }

    /// 셸 없이 실행. 출력(표준 출력+오류)은 짧으므로 파이프 하나로 끝까지 읽는다.
    private func run(_ path: String, _ args: [String], stdin: String? = nil) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        let input = Pipe()
        p.standardInput = stdin == nil ? FileHandle.nullDevice : input
        do { try p.run() } catch { return (-1, "\(error)") }
        if let stdin {
            input.fileHandleForWriting.write(Data(stdin.utf8))
            try? input.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    /// 열린 연결 수. 메인 큐에서만 바꾼다.
    private var active = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = HelperInterface.make()
        connection.exportedObject = HelperService()
        // 동기로 올린다: 비동기면 이미 줄 선 유휴 타이머가 0을 보고 요청 도중에 끝낼 수 있다.
        DispatchQueue.main.sync { self.active += 1 }
        connection.invalidationHandler = { [self] in
            DispatchQueue.main.async {
                self.active -= 1
                self.exitWhenIdle()
            }
        }
        connection.resume()
        return true
    }

    func exitWhenIdle() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.active == 0 { exit(0) } }
    }
}

// scutil이 표준 입력을 다 읽기 전에 끝나도 헬퍼가 SIGPIPE로 죽지 않게.
signal(SIGPIPE, SIG_IGN)
let listener = NSXPCListener(machServiceName: HelperIdentity.label)
// 서명 요건에 맞지 않는 클라이언트는 연결 단계에서 거절된다.
listener.setConnectionCodeSigningRequirement(HelperIdentity.clientRequirement)
let delegate = ListenerDelegate()
listener.delegate = delegate
listener.resume()
delegate.exitWhenIdle()
dispatchMain()
