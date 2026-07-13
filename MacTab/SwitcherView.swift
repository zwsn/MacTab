import Combine
import SwiftUI
import MacTabCore

struct SwitcherDisplayItem: Identifiable {
    let id: Int
    let icon: NSImage
    let title: String
}

@MainActor
final class SwitcherViewModel: ObservableObject {
    @Published var items: [SwitcherDisplayItem] = []
    @Published var selectedIndex: Int = 0
    @Published var appearance = AppearanceSettings.current
    var onItemClicked: ((Int) -> Void)?
    var onItemHovered: ((Int) -> Void)?
}

/// 仿原生 Cmd+Tab 的面板:毛玻璃圆角容器,条目按行排列(超过最大宽度自动换行),
/// 选中项圆角高亮,图标下显示截断标题。图标/文字尺寸、宽度上限均来自外观设置。
struct SwitcherView: View {
    @ObservedObject var model: SwitcherViewModel

    var body: some View {
        let appearance = model.appearance
        let columns = appearance.columns(for: model.items.count)
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: AppearanceSettings.cellSpacing) {
                    ForEach(rowRanges(columns: columns), id: \.lowerBound) { range in
                        HStack(spacing: AppearanceSettings.cellSpacing) {
                            ForEach(model.items[range]) { item in
                                cell(item, appearance: appearance)
                                    .id(item.id)
                            }
                        }
                    }
                }
                .padding(AppearanceSettings.containerPadding)
            }
            .fixedSize()
            .onChange(of: model.selectedIndex) { _, newValue in
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
            }
        }
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func rowRanges(columns: Int) -> [Range<Int>] {
        stride(from: 0, to: model.items.count, by: columns).map {
            $0..<min($0 + columns, model.items.count)
        }
    }

    private func cell(_ item: SwitcherDisplayItem, appearance: AppearanceSettings) -> some View {
        let selected = item.id == model.selectedIndex
        return VStack(spacing: 4) {
            Image(nsImage: item.icon)
                .resizable()
                .frame(width: appearance.iconSize, height: appearance.iconSize)
            Text(item.title)
                .font(.system(size: appearance.titleFontSize))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .frame(width: appearance.cellWidth, height: appearance.cellHeight)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Color.primary.opacity(0.18) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { model.onItemHovered?(item.id) }
        }
        .onTapGesture { model.onItemClicked?(item.id) }
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
