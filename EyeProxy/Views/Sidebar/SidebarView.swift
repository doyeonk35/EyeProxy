import AppKit
import EyeProxyKit
import SwiftUI

/// Proxyman 하이어라키(스펙 §5): Favorites ▸ Pinned·Groups, Remote devices, All ▸ All Requests·Apps·Domains, 맨 아래 필터 칸.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(SessionTab.self) private var tab
    @Environment(\.openWindow) private var openWindow
    /// 기본값과 다르게 펼치거나 접은 줄의 키.
    @State private var toggled: Set<String> = []
    @State private var addingPin = false
    @State private var filterFindID = UUID()
    @FocusState private var filterFocused: Bool

    var body: some View {
        @Bindable var tab = tab
        let tree = tab.sidebarTree
        VStack(spacing: 0) {
            List(selection: $tab.sidebarSelection) {
                Section("Favorites") {
                    DisclosureGroup(isExpanded: expansion("pinned")) {
                        if tree.pinned.isEmpty, tab.sidebarFilterText.isEmpty {
                            Text("도메인을 우클릭해 고정").foregroundStyle(.secondary)
                        }
                        ForEach(rows(tree.pinned, "pin", \.host)) { domainRow($0.node, icon: "pin.fill") }
                    } label: {
                        Label("Pinned", systemImage: "pin")
                    }
                    DisclosureGroup(isExpanded: expansion("groups")) {
                        if tree.groups.isEmpty, tab.sidebarFilterText.isEmpty {
                            Text("⇧⌘K로 그룹 만들기").foregroundStyle(.secondary)
                        }
                        ForEach(rows(tree.groups, "group", \.id.uuidString)) { groupRow($0.node) }
                    } label: {
                        Label("Groups", systemImage: "square.stack")
                    }
                }
                if !tree.remoteDevices.isEmpty {
                    Section("Remote devices") {
                        ForEach(rows(tree.remoteDevices, "device", \.address)) { row in
                            let device = row.node
                            DisclosureGroup(isExpanded: expansion("device|\(device.address)")) {
                                ForEach(rows(device.hosts, "device|\(device.address)", \.host)) { hostRow($0.node, icon: "globe", tag: .scope(FlowScope(device: device.address, host: $0.node.host))) }
                            } label: {
                                Label(device.displayName, systemImage: icon(device.kind))
                                    .badge(device.count)
                                    .tag(SidebarItem.scope(FlowScope(device: device.address)))
                                    .contextMenu {
                                        openAsNewTab(.scope(FlowScope(device: device.address)))
                                        enableAllDomains("이 기기가 이 탭에서 쓴 모든 도메인을 SSL Proxying List에 넣기") {
                                            await model.enableSSLProxying(forHosts: tab.session.flows.filter { $0.clientAddress == device.address }.map(\.request.host))
                                        }
                                    }
                            }
                        }
                    }
                }
                Section("All") {
                    Label("All Requests", systemImage: "tray.full")
                        .badge(tab.sidebarFlowCount)
                        .tag(SidebarItem.allFlows)
                    DisclosureGroup(isExpanded: expansion("apps")) {
                        ForEach(rows(tree.apps, "app", \.groupKey)) { row in
                            let app = row.node
                            DisclosureGroup(isExpanded: expansion("app|\(app.groupKey)", default: false)) {
                                ForEach(rows(app.hosts, "app|\(app.groupKey)", \.host)) { hostRow($0.node, icon: "globe", tag: .scope(FlowScope(device: SidebarTree.thisMac, process: app.groupKey, host: $0.node.host))) }
                            } label: {
                                Label { Text(app.displayName) } icon: { AppIcon(path: app.path) }
                                    .badge(app.count)
                                    .tag(SidebarItem.scope(FlowScope(device: SidebarTree.thisMac, process: app.groupKey)))
                                    .contextMenu {
                                        openAsNewTab(.scope(FlowScope(device: SidebarTree.thisMac, process: app.groupKey)))
                                        enableAllDomains("이 앱이 이 탭에서 쓴 모든 도메인을 SSL Proxying List에 넣기") {
                                            await model.enableSSLProxying(forHostsOfApp: app.groupKey, in: tab)
                                        }
                                    }
                            }
                        }
                    } label: {
                        Label("Apps", systemImage: "square.grid.2x2")
                            .badge(tree.appsCount)
                            .tag(SidebarItem.scope(FlowScope(device: SidebarTree.thisMac)))
                            .help("이 Mac의 앱(프로세스)별 요청")
                    }
                    DisclosureGroup(isExpanded: expansion("domains")) {
                        ForEach(rows(tree.domains, "domain", \.host)) { domainRow($0.node, icon: "globe") }
                    } label: {
                        Label("Domains", systemImage: "globe")
                            .badge(tab.sidebarFlowCount)
                    }
                }
            }
            Divider()
            HStack(spacing: 6) {
                Button { addingPin = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.borderless)
                    .help("Pinned에 도메인 추가")
                TextField("Filter (⌘⇧F)", text: $tab.sidebarFilterText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($filterFocused)
                    .onExitCommand { tab.sidebarFilterText = "" }
                    .help("사이드바 항목 이름으로 거르기 (⌘⇧F)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .focusedValue(\.sidebarFilter, DetailFind(id: filterFindID, open: { filterFocused = true }))
        .sheet(isPresented: $addingPin) { AddPinnedDomainSheet() }
    }

    /// 사이드바 List(NSOutlineView)는 줄 id가 목록 전체에서 하나여야 한다. 같은 호스트가 기기·Domains·Pinned에 함께 나오므로
    /// 섹션 접두어를 붙인다 — 겹치면 펼침이 먹지 않고 줄이 어긋나다가 AppKit 예외로 죽는다.
    private func rows<N>(_ nodes: [N], _ prefix: String, _ key: KeyPath<N, String>) -> [SidebarRow<N>] {
        nodes.map { SidebarRow(id: "\(prefix)|\($0[keyPath: key])", node: $0) }
    }

    /// 거르는 중이면 맞는 줄이 보이게 모두 펼친다.
    private func expansion(_ key: String, default open: Bool = true) -> Binding<Bool> {
        Binding(
            get: { !tab.sidebarFilterText.isEmpty || toggled.contains(key) != open },
            set: { if $0 != open { toggled.insert(key) } else { toggled.remove(key) } }
        )
    }

    /// Pinned·Domains의 도메인: 펼치면 경로 트리. 경로 트리는 펼친 도메인만 AppModel이 계산한다.
    @ViewBuilder
    private func domainRow(_ node: HostNode, icon: String) -> some View {
        let row = hostRow(node, icon: icon, tag: .host(node.host))
        if tab.sidebarTree.hostsWithPaths.contains(node.host) {
            DisclosureGroup(isExpanded: Binding(
                get: { tab.expandedDomains.contains(node.host) },
                set: { if $0 { tab.expandedDomains.insert(node.host) } else { tab.expandedDomains.remove(node.host) } }
            )) {
                OutlineGroup(KeyedPath.tree(tab.pathTrees[node.host] ?? [], host: node.host), children: \.children) { keyed in
                    let path = keyed.node
                    Label("/" + path.segment, systemImage: path.children.isEmpty ? "doc" : "folder")
                        .badge(path.count)
                        .tag(SidebarItem.path(host: node.host, prefix: path.fullPath))
                        .contextMenu { openAsNewTab(.path(host: node.host, prefix: path.fullPath)) }
                }
            } label: { row }
        } else {
            row
        }
    }

    private func hostRow(_ node: HostNode, icon: String, tag: SidebarItem) -> some View {
        let host = node.host
        let isPinned = model.settings.pinnedHosts.contains(host)
        return Label(host, systemImage: icon)
            .badge(node.count)
            .tag(tag)
            .contextMenu {
                openAsNewTab(tag)
                Divider()
                Button(isPinned ? "Unpin" : "Pin") { model.settings.togglePin(host) }
                    .help(isPinned ? "Pinned에서 빼기" : "Pinned에 고정")
                Button("Enable SSL Proxying") { Task { await model.enableSSLProxying(for: host) } }
                    .help("이 도메인을 SSL Proxying List에 넣고 복호화 켜기")
                Button("Copy Domain") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(host, forType: .string)
                }
                .help("도메인 이름 복사")
            }
    }

    /// Favorites ▸ Groups 줄(스펙 §4.1): 배지는 그룹에 맞는 요청 수.
    private func groupRow(_ node: GroupNode) -> some View {
        let g = node.group
        return Label(g.displayName, systemImage: "folder")
            .badge(node.count)
            .tag(SidebarItem.group(g))
            .contextMenu {
                openAsNewTab(.group(g))
                Divider()
                Button("Edit…") { tab.groupSheet = .init(draft: g, isEditing: true) }
                    .help("이 그룹의 도메인·앱 고치기")
                Button("Enable SSL Proxying") { Task { await model.enableSSLProxyingConfirmingAllHTTPS(forHosts: g.hostPatterns) } }
                    .disabled(g.hostPatterns.isEmpty)
                    .help("이 그룹의 도메인 패턴을 SSL Proxying List에 넣고 복호화 켜기")
                Button("Export…") { model.exportHostList(g.hostPatterns, suggestedName: g.displayName) }
                    .disabled(g.hostPatterns.isEmpty)
                    .help("이 그룹의 도메인 패턴을 호스트 목록 파일로 저장")
                Button("Delete") { model.settings.deleteGroup(id: g.id) }
                    .help("Groups에서 지우기 — 이미 이 그룹을 보는 탭은 그대로")
            }
    }

    /// 우클릭 맨 위(스펙 §4.4): 같은 세션을 보고 이 항목을 고른 새 탭.
    private func openAsNewTab(_ item: SidebarItem) -> some View {
        Button("Open as New Tab") { openWindow(id: "main", value: model.newTabID(sharing: tab, selecting: item)) }
            .help("이 항목을 고른 새 탭 열기")
    }

    /// 기기·앱 우클릭(스펙 §4.5): 그 기기·앱이 이 탭 세션에서 쓴 호스트 전부. 사이드바 거르기와 무관하다.
    private func enableAllDomains(_ help: LocalizedStringKey, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button("Enable SSL Proxying for All Domains") { Task { await action() } }
            .help(help)
    }

    private func icon(_ kind: DeviceKind) -> String {
        switch kind {
        case .thisMac: "laptopcomputer"
        case .appleTV: "appletv"
        case .iPhone: "iphone"
        case .iPad: "ipad"
        case .androidTV, .googleTV: "tv"
        case .androidPhone: "smartphone"
        case .unknown: "display"
        }
    }
}

private struct SidebarRow<Node>: Identifiable {
    let id: String
    let node: Node
}

/// 경로 트리 줄. 여러 도메인을 펼치면 같은 경로(`/v1` 등)가 겹치므로 id에 호스트를 붙인다.
private struct KeyedPath: Identifiable {
    let id: String
    let node: PathNode
    /// OutlineGroup용: 잎이면 nil(펼침 표시 없음).
    let children: [KeyedPath]?

    static func tree(_ nodes: [PathNode], host: String) -> [KeyedPath] {
        nodes.map { KeyedPath(id: "path|\(host)|\($0.fullPath)", node: $0,
                              children: $0.children.isEmpty ? nil : tree($0.children, host: host)) }
    }
}

/// 사이드바 `+`: Pinned에 도메인 하나 추가. URL을 붙여 넣으면 호스트만 쓴다.
private struct AddPinnedDomainSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var host: String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: t)?.host ?? t
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add Pinned Domain").font(.headline)
            TextField("api.example.com", text: $text)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: add)
                    .keyboardShortcut(.defaultAction)
                    .disabled(host.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func add() {
        guard !host.isEmpty else { return }
        if !model.settings.pinnedHosts.contains(host) { model.settings.togglePin(host) }
        dismiss()
    }
}
