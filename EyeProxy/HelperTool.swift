import EyeProxyKit
import Foundation
import ServiceManagement

/// 관리자 권한 헬퍼 도구(launchd 데몬, SMAppService). 한 번 설치·승인하면 macOS 프록시를 켜고 끌 때 비밀번호를 묻지 않는다.
enum HelperTool {
    static var service: SMAppService { .daemon(plistName: HelperIdentity.plistName) }
}

struct HelperError: LocalizedError {
    let errorDescription: String?
}

/// 헬퍼가 켜져 있으면 헬퍼로, 아니거나 헬퍼에 닿지 못하면 osascript(비밀번호)로 실행한다.
/// 헬퍼 정책이 받지 않을 명령(예상 밖의 긴 목록 등)은 헬퍼에 보내지 않고 바로 osascript로 — 거절돼 프록시가 안 꺼지는 일이 없게.
struct HelperOrOsascriptRunner: PrivilegedRunner {
    private let fallback = OsascriptRunner()

    func networksetup(_ commands: [[String]]) async throws {
        if HelperCommandPolicy.allowsNetworksetup(commands), try await viaHelper({ $0.runNetworksetup(commands, reply: $1) }) { return }
        try await fallback.networksetup(commands)
    }

    func scutil(_ script: String) async throws {
        if HelperCommandPolicy.allowsScutil(script), try await viaHelper({ $0.runScutil(script, reply: $1) }) { return }
        try await fallback.scutil(script)
    }

    /// true: 헬퍼가 실행에 성공했다. false: 헬퍼를 쓸 수 없다(미설치·미승인·연결 실패) → 호출자가 osascript로.
    /// 헬퍼가 명령을 실행했지만 실패(또는 거절)하면 그 사유로 throw — 같은 명령을 비밀번호로 다시 돌리지 않는다.
    private func viaHelper(_ call: (ProgHelperProtocol, @escaping @Sendable (String?) -> Void) -> Void) async throws -> Bool {
        guard HelperTool.service.status == .enabled else { return false }
        let outcome: Result<String?, any Error> = await withCheckedContinuation { cont in
            let connection = NSXPCConnection(machServiceName: HelperIdentity.label, options: .privileged)
            let once = ResumeOnce(cont, connection: connection)
            connection.remoteObjectInterface = HelperInterface.make()
            // 같은 팀이 서명한 헬퍼가 아니면 연결하지 않는다.
            connection.setCodeSigningRequirement(HelperIdentity.helperRequirement)
            connection.invalidationHandler = { once.resume(.failure(HelperError(errorDescription: "헬퍼 연결이 끊겼습니다"))) }
            connection.resume()
            // 등록은 됐지만 launchd가 헬퍼를 못 띄우면(앱을 옮김·헬퍼 경로 바뀜) 오류도 응답도 오지 않는다 → osascript로.
            // 명령은 같은 값을 다시 써도 되는 설정이라, 늦게라도 헬퍼가 실행했어도 한 번 더 돌리는 것은 안전하다.
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
                once.resume(.failure(HelperError(errorDescription: "헬퍼가 응답하지 않습니다")))
            }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ once.resume(.failure($0)) }) as? ProgHelperProtocol else {
                once.resume(.failure(HelperError(errorDescription: "헬퍼 인터페이스를 만들지 못했습니다")))
                return
            }
            call(proxy) { once.resume(.success($0)) }
        }
        switch outcome {
        case .failure: return false
        case .success(nil): return true
        case .success(let message?): throw HelperError(errorDescription: message)
        }
    }
}

/// XPC 응답·오류·연결 끊김·시간 초과 중 먼저 온 하나로만 continuation을 끝내고 연결을 닫는다(헬퍼는 연결이 없으면 곧 끝난다).
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Result<String?, any Error>, Never>?
    private let connection: NSXPCConnection

    init(_ continuation: CheckedContinuation<Result<String?, any Error>, Never>, connection: NSXPCConnection) {
        self.continuation = continuation
        self.connection = connection
    }

    func resume(_ result: Result<String?, any Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        guard let c else { return }
        c.resume(returning: result)
        connection.invalidate()
    }
}
