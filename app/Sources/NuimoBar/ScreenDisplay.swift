import AppKit
import SwiftUI

/// Shows on the Mac's screen what the Nuimo is doing: its LED matrix on glass, with a caption.
/// The panel never takes focus or clicks.
final class ScreenDisplay {
    private static let size = NSSize(width: 232, height: 280)

    private let model = ScreenDisplayModel()
    private var hideTimer: Timer?

    var isEnabled = true { didSet { if !isEnabled { hide() } } }

    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.contentView = NSHostingView(rootView: ScreenDisplayView(model: model))
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.ignoresMouseEvents = true
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        // The lights are white, so the glass stays dark in either system appearance.
        p.appearance = NSAppearance(named: .darkAqua)
        p.alphaValue = 0
        return p
    }()

    func show(_ matrix: LEDMatrix, title: String, detail: String = "", seconds: Double) {
        guard isEnabled else { return }
        model.matrix = matrix
        model.title = title
        model.detail = detail
        if hideTimer == nil { place() }
        hideTimer?.invalidate()
        // Some frames are too brief on the Nuimo for a caption to be read.
        let timer = Timer(timeInterval: max(1.2, seconds), repeats: false) { [weak self] _ in self?.hide() }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
        fade(to: 1)
    }

    /// Bottom centre of the screen the pointer is on.
    private func place() {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        panel.setFrame(NSRect(origin: NSPoint(x: area.midX - Self.size.width / 2, y: area.minY + 48), size: Self.size),
                       display: true)
        panel.orderFrontRegardless()
    }

    private func hide() {
        guard hideTimer != nil else { return }
        hideTimer?.invalidate()
        hideTimer = nil
        fade(to: 0) { [weak self] in
            guard let self, self.hideTimer == nil else { return }
            self.panel.orderOut(nil)
        }
    }

    private func fade(to alpha: CGFloat, then done: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = alpha > 0 ? 0.12 : 0.3
            panel.animator().alphaValue = alpha
        }, completionHandler: done)
    }
}

private final class ScreenDisplayModel: ObservableObject {
    @Published var matrix = LEDMatrix()
    @Published var title = ""
    @Published var detail = ""
}

private struct ScreenDisplayView: View {
    @ObservedObject var model: ScreenDisplayModel

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                ForEach(0..<9, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(0..<9, id: \.self) { column in
                            LEDView(isLit: model.matrix.bits[row * 9 + column])
                        }
                    }
                }
            }
            if !model.title.isEmpty {
                VStack(spacing: 2) {
                    Text(model.title).font(.system(size: 15, weight: .semibold))
                    if !model.detail.isEmpty {
                        Text(model.detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                    }
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(height: 38)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(GlassBackground())
        .padding(8)
    }
}

private struct LEDView: View {
    let isLit: Bool

    var body: some View {
        Circle()
            .fill(.white.opacity(isLit ? 1 : 0.12))
            .frame(width: 10, height: 10)
            .shadow(color: .white.opacity(isLit ? 0.8 : 0), radius: 4)
            .animation(.easeOut(duration: 0.12), value: isLit)
    }
}

private struct GlassBackground: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 40, style: .continuous)
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(.black.opacity(0.45)), in: shape)
        } else {
            content.background(.ultraThinMaterial, in: shape)
        }
    }
}
