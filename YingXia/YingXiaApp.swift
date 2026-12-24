import SwiftUI

@main
struct YingXiaApp: App {
    @StateObject private var history = History()
    init() { Workspace.beginSession() }
    var body: some Scene {
        WindowGroup {
            #if YINGXIA_CI_PHOTOS && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-verifySyntheticPhoto") {
                SimulatorPhotoTest()
            } else if ProcessInfo.processInfo.arguments.contains("-verifySyntheticRepair") {
                NavigationStack { Editor(tool: .repairVideo) }.environmentObject(history).tint(Color.ink)
            } else {
                Home().environmentObject(history).tint(Color.ink)
            }
            #else
            Home().environmentObject(history).tint(Color.ink)
            #endif
        }
    }
}

@MainActor
final class History: ObservableObject {
    @Published private(set) var items: [Product] = []
    func add(_ item: Product) { items.insert(item, at: 0) }
    func remove(_ offsets: IndexSet) {
        for index in offsets { Workspace.discard(items[index].folder) }
        items.remove(atOffsets: offsets)
    }
}

extension Color {
    static let ink = Color(red: 0.26, green: 0.35, blue: 0.94)
    static let panel = Color(uiColor: .secondarySystemGroupedBackground)
    static let paper = Color(uiColor: .systemGroupedBackground)
}

extension Category {
    var tint: Color {
        switch self {
        case .image: return Color(red: 0.02, green: 0.58, blue: 0.48)
        case .audio: return Color(red: 0.61, green: 0.31, blue: 0.88)
        default: return .ink
        }
    }
}

struct Glyph: View {
    let tool: Tool
    var body: some View {
        Image(systemName: tool.symbol)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(tool.category.tint)
            .frame(width: 40, height: 40)
            .background(tool.category.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
    }
}

struct Home: View {
    @State private var filter: Category = .all
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hero: Bool { term.isEmpty && filter == .all }
    private var results: [Tool] {
        Tool.allCases.filter { !(hero && $0 == .live) && $0.matches(term, in: filter) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if hero { liveCard }
                    Picker("分类", selection: $filter) {
                        ForEach(Category.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if results.isEmpty {
                        ContentUnavailableView.search(text: term)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 260 : 148),
                                                     spacing: 12)], spacing: 12) {
                            ForEach(results) { tool in
                                NavigationLink(value: tool) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Glyph(tool: tool)
                                            Spacer()
                                            Image(systemName: "chevron.right")
                                                .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                                        }
                                        Text(tool.rawValue).font(.headline).padding(.top, 5)
                                        Text(tool.hint).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(2, reservesSpace: true)
                                    }
                                    .padding(15).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("tool." + tool.rawValue)
                            }
                        }
                    }
                    Label("在此设备上处理，原文件保持不变", systemImage: "lock")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.bottom, 12)
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .background(Color.paper)
            .navigationTitle("映匣")
            .searchable(text: $query, prompt: "搜索工具或格式")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { HistoryScreen() } label: {
                        Label("本次导出", systemImage: "clock.arrow.circlepath").labelStyle(.titleAndIcon)
                    }
                    .accessibilityIdentifier("history")
                }
            }
            .navigationDestination(for: Tool.self) { Editor(tool: $0) }
            .navigationDestination(for: Product.self) { ResultScreen(product: $0) }
        }
    }

    private var liveCard: some View {
        NavigationLink(value: Tool.live) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    Label("实况照片", systemImage: "livephoto")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
                    Text("视频转实况").font(.title3.bold())
                    Text("从视频制作或导入配对").font(.caption)
                    Image(systemName: "arrow.right.circle.fill")
                        .font(.title).foregroundStyle(Color.ink).padding(.top, 6)
                }
                .layoutPriority(1)
                if !typeSize.isAccessibilitySize {
                    Image("Landscape").resizable().scaledToFit().accessibilityHidden(true)
                }
            }
            .foregroundStyle(Color(red: 0.10, green: 0.16, blue: 0.37))
            .padding(.leading, 19).padding(.vertical, 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(red: 0.90, green: 0.95, blue: 1),
                                                  Color(red: 0.81, green: 0.82, blue: 1)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 23))
        }.buttonStyle(.plain)
        .accessibilityIdentifier("tool." + Tool.live.rawValue)
    }
}

private struct HistoryScreen: View {
    @EnvironmentObject private var history: History
    @State private var confirming = false
    var body: some View {
        List {
            Section {
                ForEach(history.items) { product in
                    NavigationLink(value: product) {
                        HStack(spacing: 14) {
                            Glyph(tool: product.tool)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(product.tool.rawValue).font(.headline)
                                HStack {
                                    Text(product.date, style: .time)
                                    Text(sizeString(product.bytes))
                                }.foregroundStyle(.secondary).font(.footnote)
                            }
                        }
                    }
                }.onDelete { history.remove($0) }
            } footer: {
                if !history.items.isEmpty {
                    Text("这里的结果只保留到下次启动。需要长期保留的文件，请先存入相册或「文件」。")
                }
            }
        }
        .overlay {
            if history.items.isEmpty {
                ContentUnavailableView("暂无导出", systemImage: "tray",
                                       description: Text("本次处理的结果会显示在这里。"))
            }
        }
        .navigationTitle("本次导出")
        .toolbar {
            if !history.items.isEmpty {
                Button("清空", role: .destructive) { confirming = true }
            }
        }
        .confirmationDialog("清空缓存不会影响已保存的文件", isPresented: $confirming) {
            Button("清空本次导出", role: .destructive) { history.remove(IndexSet(history.items.indices)) }
        }
    }
}
