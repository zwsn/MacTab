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
    var onItemClicked: ((Int) -> Void)?
    var onItemHovered: ((Int) -> Void)?
}

/// 仿原生 Cmd+Tab 的横条:毛玻璃圆角容器 + 图标行,选中项圆角高亮,图标下显示 ≤5 字符标题。
struct SwitcherView: View {
    @ObservedObject var model: SwitcherViewModel

    private static let iconSize: CGFloat = 64
    private static let cellWidth: CGFloat = 88
    private static let cellHeight: CGFloat = 96

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(model.items) { item in
                        cell(item)
                            .id(item.id)
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: maxPanelWidth())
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

    private func cell(_ item: SwitcherDisplayItem) -> some View {
        let selected = item.id == model.selectedIndex
        return VStack(spacing: 4) {
            Image(nsImage: item.icon)
                .resizable()
                .frame(width: Self.iconSize, height: Self.iconSize)
            Text(item.title)
                .font(.system(size: 11))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .frame(width: Self.cellWidth, height: Self.cellHeight)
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

    private func maxPanelWidth() -> CGFloat {
        (NSScreen.main?.visibleFrame.width ?? 1440) * 0.9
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
