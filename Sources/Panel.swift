import AppKit
import SwiftUI

extension TileLayout {
    var title: String {
        switch self {
        case .grid: "网格"
        case .columns: "分列"
        case .rows: "分行"
        case .leftMain: "左主窗"
        case .rightMain: "右主窗"
        }
    }
}

// White text and controls keep the same contrast in both system appearances.
private let controlBlue = Color(red: 0.14, green: 0.35, blue: 0.88)

private struct PaneSwitch: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                if showsLabel { configuration.label }
                Capsule()
                    .fill(configuration.isOn ? controlBlue : Color.secondary.opacity(0.38))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white)
                            .shadow(color: .black.opacity(0.17), radius: 1, y: 1)
                            .frame(width: 16, height: 16)
                            .padding(2)
                    }
            }
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct LayoutChoice: View {
    let layout: TileLayout
    let selected: Bool
    let gap: CGFloat
    let ratio: CGFloat
    let action: () -> Void

    // Keep previews in sync with the tiler, exaggerating small gaps for legibility.
    private var miniature: some View {
        Canvas { context, size in
            let scale: CGFloat = 8
            let area = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            let frames = TileGeometry.frames(
                in: area, count: layout == .grid ? 4 : 3, layout: layout,
                gap: 19 + gap * 0.5, mainRatio: ratio
            )
            let ink = selected ? Color.white : Color.primary.opacity(0.67)
            for rect in frames {
                let tile = rect.applying(.init(scaleX: 1 / scale, y: 1 / scale))
                context.stroke(Path(roundedRect: tile, cornerRadius: 1.7),
                               with: .color(ink), lineWidth: 1.15)
            }
        }
        .frame(width: 45, height: 31)
        .accessibilityHidden(true)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(spacing: 4) {
                miniature
                Text(layout.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : .primary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 65)
            .background {
                if selected {
                    shape.fill(LinearGradient(
                        colors: [controlBlue, Color(red: 0.39, green: 0.25, blue: 0.86)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .shadow(color: controlBlue.opacity(0.23), radius: 4, y: 2)
                } else {
                    shape.fill(PaneTheme.surface)
                }
            }
            .overlay { shape.strokeBorder(selected ? .white.opacity(0.24) : PaneTheme.line) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AdjustmentRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let readout: String

    // Quantize the stored value, without drawing a tick for every point or percent.
    private var snapped: Binding<Double> {
        Binding(get: { value }, set: {
            let next = min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step))
            if value != next { value = next }
        })
    }

    var body: some View {
        HStack(spacing: 13) {
            Text(title).font(.system(size: 12))
            Slider(value: snapped, in: range)
                .controlSize(.small)
                .accessibilityLabel(title)
                .accessibilityValue(readout)
            Text(readout)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .frame(width: 48, height: 21)
                .background(PaneTheme.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(PaneTheme.line) }
                .accessibilityHidden(true)
        }
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel

    private var canArrange: Bool {
        guard model.trusted, !model.restoringSelection else { return false }
        guard model.specificWindows else { return true }
        return !model.windowsLoading && model.windowError.isEmpty &&
            model.choices.contains { model.isChosen($0.id) }
    }

    var body: some View {
        let compact = model.specificWindows
        let height = min(620, (NSScreen.screens.map(\.visibleFrame.height).min() ?? 680) - 38)
        // Reserve space for chrome, layout, tools and transient notices before
        // choosing how many whole rows can be visible without scrolling.
        let notices: CGFloat = (model.detail.isEmpty ? 0 : 44)
            + (model.cardNotice.isEmpty && !model.capturing ? 0 : 60)
            + (model.trusted ? 0 : 40)
        let room = height - (compact ? 438 : 445) - notices
        let rows = min(6, Int(floor(room / WindowPicker.rowHeight)))
        return VStack(alignment: .leading, spacing: compact ? 9 : 13) {
            header
            if room < 0 || (compact && model.trusted && rows < 2) {
                // Keep the actions visible. Never nest two vertical scroll areas.
                ScrollView { controls(rowLimit: nil) }
                    .frame(height: max(110, height - (compact ? 126 : 146)))
            } else {
                controls(rowLimit: rows)
            }
            PaneTheme.line.frame(height: 1)
            footer
        }
        .padding(.horizontal, 17)
        .padding(.vertical, compact ? 12 : 15)
        .frame(width: 384)
        .fixedSize(horizontal: false, vertical: true)
        .background(PaneTheme.panel)
        .tint(PaneTheme.accent)
    }

    private var header: some View {
        HStack(spacing: 9) {
            if let icon = NSApplication.shared.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("PaneFold")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                HStack(spacing: 5) {
                    Circle()
                        .fill(model.trusted ? (model.enabled ? PaneTheme.accent : .secondary) : .orange)
                        .frame(width: 6, height: 6)
                    Text(model.status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(model.status)
                }
            }
            Spacer(minLength: 4)
            Toggle("自动排列", isOn: $model.enabled)
                .toggleStyle(PaneSwitch())
                .font(.system(size: 12, weight: .medium))
                .fixedSize()
                .help("打开或关闭窗口时自动调整布局  ⌃⌥⌘P")
        }
    }

    private func controls(rowLimit: Int?) -> some View {
        VStack(alignment: .leading, spacing: model.specificWindows ? 9 : 13) {
            WindowPicker(model: model, rowLimit: rowLimit)
                .disabled(model.restoringSelection)
            layoutSection
            PaneTheme.line.frame(height: 1)
            cardsSection
        }
    }

    private var layoutSection: some View {
        VStack(alignment: .leading, spacing: model.specificWindows ? 8 : 10) {
            HStack {
                Text("窗口布局").font(.headline).fixedSize()
                Spacer()
                Toggle(isOn: Binding(
                    get: { model.frontExcluded },
                    set: { if $0 != model.frontExcluded { model.toggleFrontExclusion() } }
                )) {
                    Text(model.canExclude && !model.frontAppName.isEmpty ?
                         "排除「\(model.frontAppName)」" : "排除当前应用")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(!model.canExclude)
                .help("排除后，此应用的窗口将留在当前位置。可在设置中管理排除列表。")
            }
            HStack(spacing: 7) {
                ForEach(Array(TileLayout.allCases.enumerated()), id: \.element) { index, layout in
                    LayoutChoice(layout: layout, selected: layout == model.layout,
                                 gap: model.gap, ratio: model.mainRatio) {
                        model.layout = layout
                    }
                    .help("\(layout.title)  ⌃⌥⌘\(index + 1)")
                }
            }
            AdjustmentRow(title: "窗口间距", value: $model.gap, range: 0...32, step: 1,
                          readout: "\(Int(model.gap.rounded())) pt")
            AdjustmentRow(title: "主窗比例", value: $model.mainRatio, range: 0.40...0.75, step: 0.01,
                          readout: "\(Int((model.mainRatio * 100).rounded()))%")
                .help("调整左主窗和右主窗布局中的主窗口宽度")
            if !model.detail.isEmpty {
                Text(model.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(model.detail)
            }
        }
    }

    private var cardsSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Text("浮笺").font(.headline)
                if model.cardCount > 0 {
                    Text("\(model.cardCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(PaneTheme.accent)
                        .padding(.horizontal, 6)
                        .frame(height: 17)
                        .background(PaneTheme.accent.opacity(0.10), in: Capsule())
                    Spacer()
                    Button(action: model.toggleCards) {
                        Label(model.cardsHidden ? "全部显示" : "全部隐藏",
                              systemImage: model.cardsHidden ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(PaneTheme.accent)
                    .help("显示或隐藏所有浮笺  ⌃⌥⌘H")
                }
            }
            HStack(spacing: 7) {
                cardAction("区域截图", icon: "viewfinder", key: "S") { model.captureCard(ocr: false) }
                    .disabled(model.capturing)
                cardAction("识别文字", icon: "text.viewfinder", key: "O") { model.captureCard(ocr: true) }
                    .disabled(model.capturing)
                cardAction("新建浮笺", icon: "square.and.pencil", key: "N", action: model.newCard)
            }
            if model.capturing || !model.cardNotice.isEmpty {
                HStack(alignment: .top, spacing: 7) {
                    if model.capturing {
                        ProgressView().controlSize(.mini).tint(PaneTheme.accent)
                    } else {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                    Text(model.cardNotice.isEmpty ? "拖动框选区域，按 Esc 取消" : model.cardNotice)
                        .font(.callout)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(model.cardNotice)
                }
            }
        }
    }

    private func cardAction(_ title: String, icon: String, key: String, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PaneTheme.accent)
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(PaneTheme.surface, in: shape)
            .overlay { shape.strokeBorder(PaneTheme.line) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help("\(title)  ⌃⌥⌘\(key)")
    }

    private var footer: some View {
        HStack(spacing: 16) {
            Button(action: model.openSettings) { Label("设置…", systemImage: "gearshape") }
                .keyboardShortcut(",", modifiers: .command)
            Button("退出", action: model.quit)
                .keyboardShortcut("q", modifiers: .command)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                guard canArrange else { return }
                model.tileNow()
            } label: {
                HStack(spacing: 6) {
                    if model.restoringSelection {
                        ProgressView().controlSize(.mini).tint(.white)
                        Text("正在恢复窗口…")
                    } else {
                        Text(model.specificWindows ? "排列选中窗口" : "立即排列")
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 28)
                .background(canArrange || model.restoringSelection ? controlBlue : Color.secondary.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(!canArrange)
            .help(model.specificWindows ? "应用勾选范围并排列所选窗口" : "按当前布局排列一次，即使自动排列已暂停")
        }
        .buttonStyle(.plain)
        .font(.system(size: 12))
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section("通用") {
                LabeledContent("登录时启动 PaneFold") {
                    Toggle("登录时启动 PaneFold", isOn: Binding(
                        get: { model.loginEnabled }, set: model.setLogin
                    ))
                    .toggleStyle(PaneSwitch(showsLabel: false))
                }
                LabeledContent("辅助功能权限") {
                    if model.trusted {
                        Label("已授权", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(PaneTheme.accent)
                    } else {
                        Button("去授权", action: model.requestAccess)
                    }
                }
                if !model.detail.isEmpty {
                    Text(model.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Section("快捷键") {
                LabeledContent {
                    keys("⌃⌥⌘ 1–5")
                } label: {
                    Text("切换布局")
                    Text(TileLayout.allCases.enumerated().map { "\($0.offset + 1) \($0.element.title)" }
                        .joined(separator: " · "))
                }
                LabeledContent("与相邻窗口交换位置") { keys("⌃⌥ ← ↑ ↓ →") }
                LabeledContent("暂停或恢复自动排列") { keys("⌃⌥⌘ P") }
                LabeledContent("区域截图") { keys("⌃⌥⌘ S") }
                LabeledContent("识别文字") { keys("⌃⌥⌘ O") }
                LabeledContent("新建浮笺") { keys("⌃⌥⌘ N") }
                LabeledContent("显示或隐藏全部浮笺") { keys("⌃⌥⌘ H") }
            }
            Section("浮笺与隐私") {
                Text("截图和文字识别需要屏幕录制权限。浮笺功能无需辅助功能权限。")
                Text("文字识别在本机完成。浮笺自动保存在这台 Mac 上，退出后仍会保留。")
            }
            Section("排除列表") {
                if model.excluded.isEmpty {
                    Text("暂无排除的应用。切到目标应用后，点击菜单栏中的 PaneFold，勾选「排除」即可。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(model.excluded.keys.sorted(by: compareNames), id: \.self) { id in
                        let name = model.excluded[id] ?? id
                        HStack {
                            VStack(alignment: .leading) {
                                Text(name)
                                Text(id)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除") { model.removeExclusion(id) }
                                .accessibilityLabel("从排除列表中移除\(name)")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(PaneTheme.panel)
        .tint(PaneTheme.accent)
        .frame(width: 464, height: 500)
    }

    private func keys(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(.primary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(PaneTheme.panel, in: RoundedRectangle(cornerRadius: 5))
            .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(PaneTheme.line) }
    }

    private func compareNames(_ lhs: String, _ rhs: String) -> Bool {
        let comparison = (model.excluded[lhs] ?? lhs).localizedStandardCompare(model.excluded[rhs] ?? rhs)
        return comparison == .orderedSame ? lhs < rhs : comparison == .orderedAscending
    }
}
