import Foundation
import Testing
@testable import EyeProxyKit

/// 헬퍼(root)가 받는 명령: 앱이 실제로 만드는 명령은 통과하고, 그 밖의 것은 막는다.
@Test func helperPolicyAllowsCommandsTheAppBuilds() {
    let backup = SystemProxyBackup(service: "USB 10/100/1000 LAN", httpEnabled: true, httpHost: "proxy.corp", httpPort: 8080,
                                   httpsEnabled: false, httpsHost: "", httpsPort: 0, bypass: ["*.local", "169.254/16"])
    #expect(HelperCommandPolicy.allowsNetworksetup(SystemProxyCommands.enable(service: "Wi-Fi", host: "127.0.0.1", port: 9090, bypass: [])))
    #expect(HelperCommandPolicy.allowsNetworksetup(SystemProxyCommands.restore(backup)))
    #expect(HelperCommandPolicy.allowsNetworksetup(SystemProxyCommands.turnOffOwn(service: "Wi-Fi", http: (true, "127.0.0.1", 9090),
                                                                                   https: (true, "127.0.0.1", 9090), port: 9090)))

    var d = SystemProxyCommands.ProxyDictionary()
    d.exceptions = ["*.local", "169.254/16"]
    d.other = [("ProxyAutoConfigEnable", "0"), ("ProxyAutoConfigURLString", "http://pac.example.com/proxy.pac"), ("ExcludeSimpleHostnames", "TRUE")]
    let write = SystemProxyCommands.scutilWriteProxyScript(serviceID: "8A1B-C2D3", base: d, http: ("127.0.0.1", 9090), https: nil)
    #expect(write.map(HelperCommandPolicy.allowsScutil) == true)
    #expect(SystemProxyCommands.scutilRemoveProxyScript(serviceID: "8A1B-C2D3").map(HelperCommandPolicy.allowsScutil) == true)

    // MDM·회사 바이패스 목록은 길 수 있다.
    let long = SystemProxyBackup(service: "Wi-Fi", httpEnabled: false, httpHost: "", httpPort: 0, httpsEnabled: false, httpsHost: "", httpsPort: 0,
                                 bypass: (1...200).map { "*.host\($0).example.com" })
    #expect(HelperCommandPolicy.allowsNetworksetup(SystemProxyCommands.restore(long)))
    // 생성기가 받는 값(`*` 포함 문자열, 부호 있는 숫자)은 정책도 받는다.
    var e = SystemProxyCommands.ProxyDictionary()
    e.other = [("ProxyAutoConfigURLString", "http://pac.example.com/*.pac"), ("SOCKSPort", "+5"), ("Weird", "-3")]
    let edge = SystemProxyCommands.scutilWriteProxyScript(serviceID: "A", base: e, http: nil, https: nil)
    #expect(edge != nil && edge.map(HelperCommandPolicy.allowsScutil) == true)
}

@Test func helperPolicyRejectsEverythingElse() {
    for bad: [[String]] in [
        [],
        [["-setdnsservers", "Wi-Fi", "1.1.1.1"]],
        [["-setairportpower", "en0", "off"]],
        [["-setwebproxy", "Wi-Fi", "127.0.0.1"]],                 // 포트 없음
        [["-setwebproxy", "Wi-Fi", "127.0.0.1", "99999"]],        // 범위 밖
        [["-setwebproxy", "Wi-Fi", "127.0.0.1", "9090", "on", "user", "pw"]],
        [["-setwebproxystate", "Wi-Fi", "yes"]],
        [["-setproxybypassdomains", "-Wi-Fi", "x"]],             // 옵션처럼 보이는 인자
        [["-setproxybypassdomains", "Wi-Fi", "a\nb"]],
        [["-setwebproxystate", "Wi-Fi", "on"], ["-createnetworkservice", "x", "en0"]],
    ] {
        #expect(!HelperCommandPolicy.allowsNetworksetup(bad), "\(bad)")
    }
    for bad in [
        "",
        "d.init\nset State:/Network/Service/A/Proxies",                             // quit 없음
        "d.init\nd.add HTTPEnable # 1\nquit",                                         // 쓸 키 없음
        "d.init\nset State:/Network/Global/IPv4\nquit",
        "d.init\nset Setup:/Network/Service/A/Proxies\nquit",
        "d.init\nset State:/Network/Service/A/DNS\nquit",
        "remove State:/Network/Service/A/Proxies\nremove State:/Network/Service/B/Proxies\nquit",
        "d.init\nd.add HTTPProxy 1.2.3.4; rm -rf /\nset State:/Network/Service/A/Proxies\nquit",
        "d.init\nd.add HTTP Proxy x\nset State:/Network/Service/A/Proxies\nquit",
        "open\nd.init\nset State:/Network/Service/A/Proxies\nquit",
        "d.init\nset State:/Network/Service/../Global/Proxies\nquit",
    ] {
        #expect(!HelperCommandPolicy.allowsScutil(bad), "\(bad)")
    }
}
