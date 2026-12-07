import Foundation

/// 관리자 권한으로 시스템 프록시를 바꾸는 경로. 기본은 osascript(부를 때마다 비밀번호),
/// 앱은 헬퍼 도구가 설치돼 있으면 헬퍼(비밀번호 없음)로 바꿔 넣는다.
public protocol PrivilegedRunner: Sendable {
    /// networksetup 인자 목록을 차례로 실행한다. 실패하면 throw.
    func networksetup(_ commands: [[String]]) async throws
    /// scutil 대화형 스크립트(표준 입력)를 실행한다. 실패하면 throw.
    func scutil(_ script: String) async throws
}

/// osascript `do shell script … with administrator privileges`. 부를 때마다 관리자 비밀번호를 묻는다.
public struct OsascriptRunner: PrivilegedRunner {
    public init() {}

    public func networksetup(_ commands: [[String]]) async throws {
        let quote = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let script = commands.map { (["/usr/sbin/networksetup"] + $0).map(quote).joined(separator: " ") }.joined(separator: "; ")
        _ = try await PrivilegedShell.run(script)
    }

    public func scutil(_ script: String) async throws {
        _ = try await PrivilegedShell.run("/usr/sbin/scutil <<'EYEPROXY_EOF'\n\(script)\nEYEPROXY_EOF")
    }
}
