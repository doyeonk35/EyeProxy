import Foundation

/// 헬퍼 도구(root)가 실행해도 되는 명령. 서명으로 확인된 Prog만 헬퍼에 붙지만, 그래도 프록시 설정 밖의 일은 하지 않는다.
/// EyeProxyKit(테스트)과 헬퍼 타깃에 같이 컴파일되므로 Foundation 밖의 것을 쓰지 않는다.
public enum HelperCommandPolicy {
    /// `SystemProxyCommands`가 만드는 networksetup 명령(프록시 주소·켜고 끄기·바이패스)만.
    public static func allowsNetworksetup(_ commands: [[String]]) -> Bool {
        !commands.isEmpty && commands.count <= 32 && commands.allSatisfy(allowsNetworksetupCommand)
    }

    private static func allowsNetworksetupCommand(_ c: [String]) -> Bool {
        guard let verb = c.first, c.count >= 3, c.count <= 1024,  // 바이패스 목록(MDM·회사 목록)이 길 수 있다
              // 서비스 이름·값이 옵션으로 읽히지 않게 한다.
              c.dropFirst().allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") && $0.count <= 256 && !$0.contains(where: { $0.isNewline || $0 == "\0" }) })
        else { return false }
        switch verb {
        case "-setwebproxy", "-setsecurewebproxy":
            return c.count == 4 && Int(c[3]).map { (0...65535).contains($0) } == true
        case "-setwebproxystate", "-setsecurewebproxystate":
            return c.count == 3 && (c[2] == "on" || c[2] == "off")
        case "-setproxybypassdomains":
            return true
        default:
            return false
        }
    }

    /// `SystemProxyCommands.scutil*Script`가 만드는 모양만: 사전 하나를 만들어 한 서비스의 State Proxies 키에 쓰거나 지운다.
    public static func allowsScutil(_ script: String) -> Bool {
        let lines = script.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count <= 256, lines.last == "quit" else { return false }
        var targets = 0
        for line in lines.dropLast() {
            if line == "d.init" { continue }
            if line.wholeMatch(of: #/(set|remove) State:/Network/Service/[A-Za-z0-9._-]+/Proxies/#) != nil { targets += 1; continue }
            if line.wholeMatch(of: #/d\.add [A-Za-z0-9]+ (\# [-+]?[0-9]+|\? (TRUE|FALSE)|\* [A-Za-z0-9._*/:-]+( [A-Za-z0-9._*/:-]+)*|[A-Za-z0-9._*/:?=&%+~@-]+)/#) != nil { continue }
            return false
        }
        return targets == 1
    }
}
