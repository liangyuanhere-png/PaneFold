import AppKit
import SwiftUI

struct WindowPicker: View {
    @ObservedObject var model: AppModel
    // Nil means that the parent scrolls the full controls on a short display.
    let rowLimit: Int?
    static let rowHeight: CGFloat = 30

    private let hiddenNotice = "恢复隐藏应用时，同一应用的其他窗口也可能显示"
    private let stageNotice = "仅在手动排列时尝试将台前调度窗口加入当前组"
    private let recoveryNotice = "仅点击「排列选中窗口」时，才会尝试短暂切到该窗口再返回"

    private func showsStageBadge(_ window: WindowChoice) -> Bool {
        window.isStaged && !window.isHidden && !window.isMinimized
    }

    private func notice(for window: WindowChoice) -> String {
        if window.isHidden { return hiddenNotice }
        if showsStageBadge(window) { return stageNotice }
        if window.canRecover { return recoveryNotice }
        return ""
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
        .help(specific ? "勾选要排列的窗口，也可选择最小化或已隐藏的窗口" : "排列所有符合条件的窗口，保留应用排除规则")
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
        let chosen = model.choices.filter { model.isChosen($0.id) }
        let count = chosen.count
        let total = model.choices.count
        let recovering = chosen.contains(where: \.canRecover)
        return HStack(spacing: 9) {
            Text("已选 \(count) / \(total)").fixedSize()
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
            if (recovering || chosen.contains(where: showsStageBadge)) && model.windowError.isEmpty {
                Text(recovering ? "点排列时会尝试短暂切换" : "仅手动排列时尝试加入当前组")
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .font(.system(size: 11))
                    .foregroundStyle(PaneTheme.accent)
                    .help(recovering ? recoveryNotice : stageNotice)
                    .accessibilityLabel(recovering ? recoveryNotice : stageNotice)
            } else if model.selectionPending && count > 0 && model.windowError.isEmpty {
                Text("点「排列选中窗口」生效")
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if chosen.contains(where: \.isHidden) {
                Image(systemName: "info.circle")
                    .foregroundStyle(PaneTheme.violet)
                    .frame(width: 17, height: 21)
                    .help(hiddenNotice)
                    .accessibilityLabel(hiddenNotice)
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
                message("正在读取可选窗口…", icon: "rectangle.stack")
            } else {
                message("暂无可排列的窗口", icon: "rectangle.dashed")
                    .help("打开普通应用窗口后点刷新，或在设置中检查排除列表")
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

    // Stack metadata rather than making the title compete with both labels.
    private func badges(_ window: WindowChoice) -> some View {
        let ink = window.isHidden ? PaneTheme.violet : PaneTheme.accent
        return VStack(alignment: .trailing, spacing: 0) {
            if !window.status.isEmpty {
                Text(window.status)
                    .foregroundStyle(ink)
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    .background(ink.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
            }
            if !window.display.isEmpty {
                Text(window.display)
                    .foregroundStyle(window.status.isEmpty ? PaneTheme.accent : Color.secondary)
            }
        }
        .font(.system(size: 10, weight: .medium))
        .fixedSize()
    }

    private func row(_ window: WindowChoice) -> some View {
        let chosen = model.isChosen(window.id)
        let description = [window.appName, window.title, window.status, window.display]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let hint = notice(for: window)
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
                    .frame(maxWidth: 82, alignment: .leading)
                    .layoutPriority(1)
                Text(window.title)
                    .truncationMode(.middle)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !window.status.isEmpty || !window.display.isEmpty {
                    badges(window)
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
        .help(hint.isEmpty ? description : "\(description)\n\(hint)")
        .accessibilityLabel(description)
        .accessibilityHint(hint)
        .accessibilityValue(chosen ? "已勾选" : "未勾选")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
