import Foundation

/// 앱과 헬퍼 도구가 같이 쓰는 이름·서명 요건. 앱 타깃과 ProgHelper 타깃에 같이 컴파일된다.
/// Debug(개발 서명)와 Release(Developer ID 재서명)는 번들 ID·팀이 달라 헬퍼도 따로 등록된다.
enum HelperIdentity {
    #if DEBUG
    static let appIdentifier = "com.tv.eyeproxy.debug"
    static let team = "F64BRNFSBB"
    private static let certificate = ""
    #else
    static let appIdentifier = "com.tv.eyeproxy"
    static let team = "635U6G6DF4"
    /// 배포본은 Developer ID 인증서만(같은 팀의 개발 인증서로 서명한 것은 거절).
    private static let certificate = " and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
    #endif

    /// launchd 라벨 = Mach 서비스 이름 = 헬퍼 서명 식별자(번들 ID). 실행 파일은 `Contents/MacOS/ProgHelper`.
    static let label = appIdentifier + ".helper"
    /// `Contents/Library/LaunchDaemons/<label>.plist` (빌드 스크립트가 만든다).
    static let plistName = label + ".plist"

    /// 헬퍼가 받아 주는 클라이언트: 같은 팀이 서명한 Prog 앱만.
    static let clientRequirement = #"anchor apple generic and identifier "\#(appIdentifier)" and certificate leaf[subject.OU] = "\#(team)""# + certificate
    /// 앱이 믿는 헬퍼: 같은 팀이 서명한 헬퍼만.
    static let helperRequirement = #"anchor apple generic and identifier "\#(label)" and certificate leaf[subject.OU] = "\#(team)""# + certificate
}

/// 헬퍼 XPC 인터페이스. reply의 문자열은 실패 사유(nil = 성공).
@objc(ProgHelperProtocol) protocol ProgHelperProtocol {
    func runNetworksetup(_ commands: [[String]], reply: @escaping @Sendable (String?) -> Void)
    func runScutil(_ script: String, reply: @escaping @Sendable (String?) -> Void)
}

enum HelperInterface {
    static func make() -> NSXPCInterface {
        let i = NSXPCInterface(with: ProgHelperProtocol.self)
        // [[String]]: 중첩 배열이라 허용 클래스를 알려 줘야 디코딩된다.
        i.setClasses(NSSet(objects: NSArray.self, NSString.self) as! Set<AnyHashable>,
                     for: #selector(ProgHelperProtocol.runNetworksetup(_:reply:)), argumentIndex: 0, ofReply: false)
        return i
    }
}
