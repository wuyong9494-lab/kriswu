import SwiftUI

/// 「这次更新了什么」：更新后第一次打开弹出来，设置里也能再看。新版本加了功能就改 id 和 items。
enum WhatsNew {
    /// 换成新的 id，所有人下次打开都会再弹一次
    static let id = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.1"
    static let seenKey = "whatsNewSeen"

    struct Item: Identifiable {
        var id: String { title }
        let icon: String
        let title: String
        let detail: String
    }

    static let items: [Item] = [
        Item(icon: "person.crop.circle.badge.checkmark", title: "先核验，再连接",
             detail: "在「设置」或 Yong「我的」打开「账号与数据」，检查登录、收表权限和备份。"),
        Item(icon: "calendar", title: "看本周，查整月",
             detail: "在日历切换月、周和时间轴，按需要调整今天页的常用入口。"),
        Item(icon: "tray.full", title: "按月核对工时",
             detail: "获授权的收表人可以按月查找任务，核对导出后又有变动的记录。"),
        Item(icon: "cube", title: "用本地素材制作汇报",
             detail: "从任务模板开始，制作演示稿、轨道场景和短剧分镜。"),
    ]
}

struct WhatsNewView: View {
    @Environment(\.dismiss) private var dismiss

    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let itemLayout = textSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Space.xs))
            : AnyLayout(HStackLayout(alignment: .top, spacing: DS.Space.s))
        return NavigationStack {
            List {
                Section {
                    ForEach(WhatsNew.items) { item in
                        itemLayout {
                            IconBadge(icon: item.icon, size: 36)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(DS.Font.headline)
                                Text(item.detail).font(DS.Font.body).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, DS.Space.xs)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                    }
                } header: {
                    Text("版本 \(WhatsNew.id)")
                }
            }
            .appList()
            .navigationTitle("新功能")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("知道了") { dismiss() }
                }
            }
        }
        .accessibilityAction(.escape) { dismiss() }
        .onDisappear { UserDefaults.standard.set(WhatsNew.id, forKey: WhatsNew.seenKey) }
    }
}
