import AppKit
import SwiftUI

struct WindowPicker: View {
    @ObservedObject var model: AppModel
    // Nil means that the parent scrolls the full controls on a short display.
    let rowLimit: Int?
    static let rowHeight: CGFloat = 30

    private var selected: Int {
        model.choices.reduce(0) { $0 + (model.isChosen($1.id) ? 1 : 0) }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                segment("全部窗口", icon: "rectangle.on.rectangle", specific: false)
                segment("指定窗口", icon: "checkmark.rectangle", specific: true)
            }
            .padding(3)
            .background(PaneTheme.line.opacity(0.60), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("排列范围")
            if !model.trusted {
                permission
            } else if model.specificWindows {
                VStack(spacing: 5) {
                    actions
                    windowList
                }
            }
        }
    }

    private func segment(_ title: String, icon: String, specific: Bool) -> some View {
        let active = specific == model.specificWindows
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return Button {
            if !active { model.specificWindows = specific }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12, weight: active ? .semibold : .medium))
            .foregroundStyle(active ? PaneTheme.accent : Color.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background {
                if active {
                    shape.fill(PaneTheme.surface)
                        .shadow(color: .black.opacity(0.09), radius: 2, y: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(specific ? "只排列勾选的窗口，其他窗口保持原位" : "排列所有符合条件的窗口，保留应用排除规则")
    }

    private var permission: some View {
        HStack(spacing: 7) {
            Image(systemName: "lock.shield").foregroundStyle(PaneTheme.accent)
            Text(model.specificWindows ? "授权辅助功能后即可选择和排列窗口" : "仅排列窗口需要辅助功能权限")
                .font(.system(size: 12))
            Spacer()
            Button("去授权", action: model.requestAccess)
                .buttonStyle(.plain)
                .foregroundStyle(PaneTheme.accent)
                .font(.system(size: 12, weight: .semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(PaneTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
    }

    private var actions: some View {
        let count = selected
        let total = model.choices.count
        return HStack(spacing: 9) {
            Text("已选 \(count) / \(total)")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
            if model.selectionPending && count > 0 && model.windowError.isEmpty {
                Text("点「排列选中窗口」生效")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(total > 0 && count == total ? "取消全选" : "全选", action: model.toggleAllWindows)
                .disabled(total == 0 || model.windowsLoading || !model.windowError.isEmpty)
            if model.windowsLoading {
                ProgressView().controlSize(.mini).frame(width: 21, height: 21)
                    .accessibilityLabel("正在刷新窗口列表")
            } else {
                Button(action: model.refreshWindows) {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 21, height: 21)
                        .contentShape(Rectangle())
                }
                .help("刷新窗口列表")
                .accessibilityLabel("刷新窗口列表")
            }
        }
        .font(.system(size: 12, weight: .medium))
        .buttonStyle(.plain)
        .frame(height: 21)
    }

    @ViewBuilder private var windowList: some View {
        if !model.windowError.isEmpty && !model.windowsLoading {
            message(model.windowError, icon: "exclamationmark.triangle", error: true)
        } else if model.choices.isEmpty {
            if model.windowsLoading {
                message("正在读取当前桌面的窗口…", icon: "rectangle.stack")
            } else {
                message("当前桌面没有可排列的窗口", icon: "rectangle.dashed")
                    .help("全屏、最小化和已排除的应用窗口不会显示在列表中")
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Group {
                if let rowLimit, model.choices.count > rowLimit {
                    ScrollView { rows }
                        .frame(height: CGFloat(rowLimit) * Self.rowHeight)
                } else {
                    rows
                }
            }
            .disabled(model.windowsLoading)
            .background(PaneTheme.surface)
            .clipShape(shape)
            .overlay { shape.strokeBorder(PaneTheme.line).allowsHitTesting(false) }
        }
    }

    private func message(_ title: String, icon: String, error: Bool = false) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).foregroundStyle(error ? Color.orange : .secondary)
            Text(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 45)
        .background(PaneTheme.surface, in: RoundedRectangle(cornerRadius: 9))
        .help(title)
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(model.choices) { window in
                row(window)
            }
        }
    }

    private func row(_ window: WindowChoice) -> some View {
        let chosen = model.isChosen(window.id)
        let description = [window.appName, window.title, window.display]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            model.toggleWindow(window.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: chosen ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(chosen ? PaneTheme.accent : .secondary)
                    .frame(width: 15)
                if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                } else {
                    Image(systemName: "macwindow").foregroundStyle(.secondary).frame(width: 20)
                }
                Text(window.appName)
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: 92, alignment: .leading)
                    .layoutPriority(1)
                Text(window.title)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !window.display.isEmpty {
                    Text(window.display)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(PaneTheme.accent)
                        .fixedSize()
                }
            }
            .lineLimit(1)
            .font(.system(size: 11))
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .background(chosen ? PaneTheme.accent.opacity(0.08) : .clear)
            .overlay(alignment: .bottom) {
                PaneTheme.line.opacity(0.68).frame(height: 0.5).padding(.leading, 59)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityValue(chosen ? "已勾选" : "未勾选")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
