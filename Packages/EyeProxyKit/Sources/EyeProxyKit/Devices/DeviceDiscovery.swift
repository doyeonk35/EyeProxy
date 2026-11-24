import dnssd
import Foundation
import Network

/// Bonjour 광고(AirPlay·Companion·Google Cast)에서 같은 네트워크 기기의 이름을 찾는다.
/// 이름을 광고하지 않는 기기(Xcode 무선 페어링만 광고하는 iPhone 등)는 광고가 가리키는 호스트 이름으로 이름을 만든다.
/// 권한이 없거나 실패하면 조용히 넘긴다.
@MainActor
public final class DeviceDiscovery {
    public private(set) var isStarted = false
    private let onFound: @MainActor (DiscoveredDevice) -> Void
    private var browsers: [NWBrowser] = []
    /// 주소마다 지금까지 알린 이름의 순위. 낮은 순위(호스트 이름)가 높은 순위(광고 이름)를 덮지 않게 한다.
    private var reportedRank: [String: Int] = [:]

    /// 광고 이름을 주는 광고와 호스트 이름만 쓰는 광고.
    nonisolated static let namedTypes = ["_airplay._tcp", "_companion-link._tcp", "_googlecast._tcp"]
    nonisolated static let hostNameTypes = ["_remotepairing._tcp", "_apple-mobdev2._tcp"]

    public init(onFound: @escaping @MainActor (DiscoveredDevice) -> Void) {
        self.onFound = onFound
    }

    // MARK: 순수 함수

    public nonisolated static func parse(serviceType: String, serviceName: String, txt: [String: String]) -> (name: String, kind: DeviceKind?)? {
        let name: String
        let model: String?
        var castModel: String?
        switch serviceType {
        case "_airplay._tcp": name = serviceName; model = txt["model"]
        case "_companion-link._tcp": name = serviceName; model = txt["rpMd"]
        case "_googlecast._tcp": name = txt["fn"] ?? ""; model = nil; castModel = txt["md"]
        default: return nil
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return (trimmed, serviceType == "_googlecast._tcp" ? castKind(model: castModel) : model.flatMap(kind(forModel:)))
    }

    /// `.changed`는 TXT가 자주 바뀌어 온다. 찾은 이름·종류가 바뀌었을 때만 다시 연결한다.
    public nonisolated static func needsResolve(serviceType: String, old: (name: String, txt: [String: String]), new: (name: String, txt: [String: String])) -> Bool {
        let a = parse(serviceType: serviceType, serviceName: old.name, txt: old.txt)
        let b = parse(serviceType: serviceType, serviceName: new.name, txt: new.txt)
        return a?.name != b?.name || a?.kind != b?.kind
    }

    public nonisolated static func normalize(_ address: String) -> String {
        address.hasPrefix("::ffff:") ? String(address.dropFirst(7)) : address
    }

    /// 이름 출처의 순위: 광고 이름 2, 호스트 이름 1.
    public nonisolated static func rank(serviceType: String) -> Int { usesHostName(serviceType: serviceType) ? 1 : 2 }

    public nonisolated static func usesHostName(serviceType: String) -> Bool { hostNameTypes.contains(serviceType) }

    /// `Test-iPhone-15.local.` → "Test iPhone 15"(iPhone). UUID 같은 이름은 버린다.
    public nonisolated static func name(fromHost host: String) -> (name: String, kind: DeviceKind?)? {
        var h = host.hasSuffix(".") ? String(host.dropLast()) : host
        if h.lowercased().hasSuffix(".local") { h = String(h.dropLast(6)) }
        guard !h.isEmpty, UUID(uuidString: h) == nil else { return nil }
        let name = h.replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        let squashed = h.lowercased().replacingOccurrences(of: "-", with: "")
        let kind: DeviceKind? = squashed.contains("iphone") ? .iPhone : squashed.contains("ipad") ? .iPad
            : squashed.contains("appletv") ? .appleTV : nil
        return (name, kind)
    }

    /// Cast 광고의 모델명(`md`)으로 종류를 짐작한다. 스피커·디스플레이(Nest·Home)와 모르는 값은 nil.
    public nonisolated static func castKind(model: String?) -> DeviceKind? {
        guard let m = model?.trimmingCharacters(in: .whitespaces).lowercased(), !m.isEmpty else { return nil }
        if ["google home", "google nest", "nest"].contains(where: m.hasPrefix) { return nil }
        if m.contains("google tv") || m.hasPrefix("chromecast") { return .googleTV }
        return .androidTV
    }

    private nonisolated static func kind(forModel model: String) -> DeviceKind? {
        if model.hasPrefix("AppleTV") { return .appleTV }
        if model.hasPrefix("iPhone") { return .iPhone }
        if model.hasPrefix("iPad") { return .iPad }
        return nil
    }

    // MARK: 네트워크 (단위 테스트 없음)

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        for type in Self.namedTypes + Self.hostNameTypes {
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] _, changes in
                let results = changes.compactMap { change -> NWBrowser.Result? in
                    switch change {
                    case .added(let r): r
                    case .changed(old: let old, new: let new, flags: _):
                        if let o = DeviceDiscovery.service(old), let n = DeviceDiscovery.service(new), !DeviceDiscovery.needsResolve(serviceType: type, old: o, new: n) { nil } else { new }
                    default: nil
                    }
                }
                Task { @MainActor in for r in results { self?.resolve(r, type: type) } }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    private nonisolated static func service(_ result: NWBrowser.Result) -> (name: String, txt: [String: String])? {
        guard case .service(let serviceName, _, _, _) = result.endpoint else { return nil }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata { txt = record.dictionary }
        return (serviceName, txt)
    }

    private func resolve(_ result: NWBrowser.Result, type: String) {
        guard let service = Self.service(result) else { return }
        if Self.usesHostName(serviceType: type) {
            HostNameLookup.start(name: service.name, type: type) { [weak self] host in
                guard let host, let parsed = Self.name(fromHost: host) else { return }
                self?.connect(result, name: parsed.name, kind: parsed.kind, rank: Self.rank(serviceType: type))
            }
            return
        }
        guard let parsed = Self.parse(serviceType: type, serviceName: service.name, txt: service.txt) else { return }
        connect(result, name: parsed.name, kind: parsed.kind, rank: Self.rank(serviceType: type))
    }

    /// 광고에 연결해 기기 IPv4 주소를 알아낸 뒤 알린다. 이미 더 높은 순위의 이름을 알린 주소면 버린다.
    private func connect(_ result: NWBrowser.Result, name: String, kind: DeviceKind?, rank: Int) {

        // 프록시는 0.0.0.0에 묶여 있어 기기 주소는 늘 IPv4다. IPv6로 연결되면 맞출 수 없다.
        let params = NWParameters.tcp
        (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let conn = NWConnection(to: result.endpoint, using: params)
        let onFound = self.onFound
        // 한 번만 처리하고 닫는다.
        nonisolated(unsafe) var done = false
        let finish: @Sendable (String?) -> Void = { [weak self] address in
            Task { @MainActor in
                guard !done else { return }
                done = true
                conn.cancel()
                guard let address, let self, (self.reportedRank[address] ?? 0) <= rank else { return }
                self.reportedRank[address] = rank
                onFound(DiscoveredDevice(address: address, name: name, kind: kind))
            }
        }
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                var address: String?
                if case .hostPort(let host, _)? = conn.currentPath?.remoteEndpoint, case .ipv4(let v4) = host {
                    address = Self.normalize(v4.debugDescription.split(separator: "%").first.map(String.init) ?? "")
                }
                finish(address)
            case .failed, .cancelled: finish(nil)
            default: break
            }
        }
        conn.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(nil) }
    }
}

/// 광고(SRV)가 가리키는 호스트 이름을 한 번 읽는다. NWBrowser·NWConnection은 IP만 주므로 DNS-SD를 직접 쓴다.
/// 5초 안에 답이 없거나 실패하면 nil.
private final class HostNameLookup: @unchecked Sendable {
    private var ref: DNSServiceRef?
    private var done = false
    private let completion: @MainActor (String?) -> Void

    private init(completion: @escaping @MainActor (String?) -> Void) { self.completion = completion }

    @MainActor static func start(name: String, type: String, completion: @escaping @MainActor (String?) -> Void) {
        let lookup = HostNameLookup(completion: completion)
        let context = Unmanaged.passRetained(lookup).toOpaque()
        var ref: DNSServiceRef?
        let error = DNSServiceResolve(&ref, 0, 0, name, type, "local.", { _, _, _, error, _, host, _, _, _, context in
            guard let context else { return }
            let lookup = Unmanaged<HostNameLookup>.fromOpaque(context).takeUnretainedValue()
            let value = error == kDNSServiceErr_NoError ? host.map { String(cString: $0) } : nil
            MainActor.assumeIsolated { lookup.finish(value) }
        }, context)
        guard error == kDNSServiceErr_NoError, let ref else {
            Unmanaged<HostNameLookup>.fromOpaque(context).release()
            completion(nil)
            return
        }
        lookup.ref = ref
        DNSServiceSetDispatchQueue(ref, .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { MainActor.assumeIsolated { lookup.finish(nil) } }
    }

    /// 한 번만 알리고 DNS-SD 참조와 잡아 둔 자신을 놓는다.
    @MainActor private func finish(_ host: String?) {
        guard !done else { return }
        done = true
        if let ref { DNSServiceRefDeallocate(ref) }
        ref = nil
        completion(host)
        Unmanaged.passUnretained(self).release()
    }
}
