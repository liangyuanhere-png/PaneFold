import AppKit
import SwiftUI

struct CardView: View {
    @ObservedObject var card: CardModel
    private var hasImage: Bool { card.image != nil }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        VStack(spacing: 0) {
            toolbar
            PaneTheme.line.frame(height: 1)
            if let image = card.image {
                VSplitView {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, minHeight: 72, idealHeight: 200, maxHeight: .infinity)
                        .background(PaneTheme.panel)
                        .accessibilityLabel("截图")
                        .contextMenu {
                            Button("复制图片", systemImage: "doc.on.doc", action: card.copyImage)
                            Button("导出图片…", systemImage: "square.and.arrow.up", action: card.exportImage)
                            Button("识别文字", systemImage: "text.viewfinder", action: card.recognize)
                                .disabled(card.recognizing)
                        }
                    editor.frame(minHeight: 48, idealHeight: 80)
                }
            } else {
                editor
            }
        }
        .background(PaneTheme.surface)
        .overlay(alignment: .bottom) {
            if !card.message.isEmpty {
                feedback
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(PaneTheme.line, lineWidth: 1).allowsHitTesting(false) }
        .tint(PaneTheme.accent)
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: hasImage ? "viewfinder" : "note.text")
                    .foregroundStyle(hasImage ? PaneTheme.accent : PaneTheme.violet)
                Text(hasImage ? "截图" : "浮笺")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                Spacer(minLength: 0)
                    .overlay { Capsule().fill(PaneTheme.line).frame(maxWidth: 24).frame(height: 3) }
            }
            .padding(.leading, 12)
            .frame(maxHeight: .infinity)
            .overlay { CardDragArea(card: card) }
            if hasImage {
                Button(action: card.recognize) {
                    HStack(spacing: 4) {
                        if card.recognizing {
                            ProgressView().progressViewStyle(.circular).controlSize(.mini).tint(PaneTheme.accent)
                        } else {
                            Image(systemName: "text.viewfinder")
                        }
                        Text(card.recognizing ? "识别中" : "识别")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .foregroundStyle(PaneTheme.accent)
                    .background(PaneTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(card.recognizing)
                .help("识别截图中的文字")
                .accessibilityLabel(card.recognizing ? "正在识别文字" : "识别截图中的文字")
            }
            tool(hasImage ? "复制图片" : "复制文字", icon: "doc.on.doc",
                 action: hasImage ? card.copyImage : card.copyText)
                .disabled(!hasImage && card.text.isEmpty)
            tool(hasImage ? "导出图片…" : "导出文字…", icon: "square.and.arrow.up",
                 action: hasImage ? card.exportImage : card.exportText)
                .disabled(!hasImage && card.text.isEmpty)
            more
            PaneTheme.line.frame(width: 1, height: 14).padding(.horizontal, 2)
            tool(card.docked ? "展开卡片" : "收起到屏幕边缘",
                 icon: card.docked ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                 action: card.toggleDock)
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.trailing, 7)
        .frame(height: 36)
        .background(LinearGradient(colors: [PaneTheme.accent.opacity(0.08), PaneTheme.violet.opacity(0.03),
                                            PaneTheme.surface], startPoint: .leading, endPoint: .trailing))
    }

    private func tool(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 25, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }

    private var more: some View {
        Menu {
            if hasImage {
                Button("复制文字", systemImage: "doc.on.doc", action: card.copyText)
                    .disabled(card.text.isEmpty)
                Button("导出文字…", systemImage: "square.and.arrow.up", action: card.exportText)
                    .disabled(card.text.isEmpty)
                Divider()
            }
            Button("放大卡片", systemImage: "plus.magnifyingglass") { card.zoom(1.2) }
            Button("缩小卡片", systemImage: "minus.magnifyingglass") { card.zoom(1 / 1.2) }
            Divider()
            Button("删除卡片", systemImage: "trash", role: .destructive, action: card.delete)
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(width: 25, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
        .accessibilityLabel("更多操作")
    }

    private var editor: some View {
        TextEditor(text: $card.text)
            .scrollContentBackground(.hidden)
            .lineSpacing(3)
            .overlay(alignment: .topLeading) {
                if card.text.isEmpty {
                    Text(hasImage ? "添加批注…" : "随手记…")
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .font(.system(size: hasImage ? 14 : 15))
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .background(PaneTheme.surface)
            .accessibilityLabel(hasImage ? "批注与识别文字" : "浮笺内容")
    }

    private var feedback: some View {
        HStack(spacing: 6) {
            Image(systemName: card.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(card.isError ? Color(red: 0.95, green: 0.62, blue: 0.08) : PaneTheme.accent)
            Text(card.message)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(PaneTheme.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(PaneTheme.line) }
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        .padding(10)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

// Only the noninteractive part of the title strip starts a native panel drag.
private struct CardDragArea: NSViewRepresentable {
    let card: CardModel

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.card = card
    }

    final class DragView: NSView {
        weak var card: CardModel?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
            card?.endedDrag()
        }
    }
}
