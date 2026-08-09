//
//  DraggableProgressBarView.swift
//  boringNotch
//
//  Created by Alexander on 2026-02-07.
//

import SwiftUI
import Defaults

public struct DraggableProgressBar: View {
    @Binding public var value: CGFloat
    public var onChange: ((CGFloat) -> Void)? = nil
    public var accentColor: Color? = nil
    public var compact: Bool = false

    @State private var isDragging = false

    public init(value: Binding<CGFloat>, onChange: ((CGFloat) -> Void)? = nil, accentColor: Color? = nil, compact: Bool = false) {
        self._value = value
        self.onChange = onChange
        self.accentColor = accentColor
        self.compact = compact
    }

    public var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.tertiary)
                Capsule()
                    .fill(fillStyle())
                    .frame(width: max(0, min(geo.size.width * value, geo.size.width)))
                    .shadow(color: shadowColor(), radius: 8, x: 3)
                    .opacity(value.isZero ? 0 : 1)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(in: geo))
            .accessibilityElement()
            .accessibilityLabel(Text(NSLocalizedString("OSD.ValueLabel", comment: "Label for OSD value slider")))
            .accessibilityValue(Text("\(Int(value * 100))%"))
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = 0.05
                switch direction {
                case .increment:
                    updateValueClamped(value + step)
                case .decrement:
                    updateValueClamped(value - step)
                default: break
                }
            }
        }
        .frame(height: compact ? (Defaults[.inlineOSD] ? 6 : 7) : (Defaults[.inlineOSD] ? (isDragging ? 8 : 5) : (isDragging ? 9 : 6)))
    }

    private func fillStyle() -> AnyShapeStyle {
        if let c = accentColor {
            if Defaults[.enableGradient] {
                return AnyShapeStyle(LinearGradient(
                    colors: [c, c.ensureMinimumBrightness(factor: 0.2)],
                    startPoint: .trailing,
                    endPoint: .leading
                ))
            } else {
                return AnyShapeStyle(c)
            }
        }

        if Defaults[.enableGradient] {
            return AnyShapeStyle(LinearGradient(
                colors: Defaults[.systemEventIndicatorUseAccent] ?
                [Color.effectiveAccent, Color.effectiveAccent.ensureMinimumBrightness(factor: 0.2)] :
                [Color.white, Color.white.opacity(0.2)],
                startPoint: .trailing,
                endPoint: .leading
            ))
        }

        return AnyShapeStyle(Defaults[.systemEventIndicatorUseAccent] ? Color.effectiveAccent : Color.white)
    }

    private func shadowColor() -> Color {
        guard Defaults[.systemEventIndicatorShadow] else { return .clear }
        if let c = accentColor { return c.ensureMinimumBrightness(factor: 0.7) }
        return Defaults[.systemEventIndicatorUseAccent] ? Color.effectiveAccent.ensureMinimumBrightness(factor: 0.7) : Color.white
    }

    private func dragGesture(in geo: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { gesture in
                withAnimation(.smooth(duration: 0.12)) {
                    isDragging = true
                    updateValue(from: gesture.location.x, in: geo.size.width)
                }
            }
            .onEnded { _ in
                withAnimation(.smooth(duration: 0.12)) {
                    isDragging = false
                }
            }
    }

    private func updateValue(from x: CGFloat, in width: CGFloat) {
        guard width > 0 else { return }
        let newValue = x / width
        updateValueClamped(newValue)
    }

    private func updateValueClamped(_ newValue: CGFloat) {
        let clamped = max(0, min(newValue, 1))
        if clamped != value {
            value = clamped
            onChange?(value)
        }
    }
}

/// A `DraggableProgressBar` that knows which backend owns the value it is displaying.
///
/// Four views render OSD sliders (closed notch, inline, open notch, and the header). Each
/// used to re-derive both "where does a drag write to" and "is this value writable at all"
/// from `Defaults[.osdBrightnessSource]` / `Defaults[.osdVolumeSource]` — two chances per
/// view to disagree with the other three. Both now come from `writer`, so the sliders that
/// are disabled are exactly the ones with nowhere to write.
struct OSDSlider: View {
    let type: SneakContentType
    @Binding var value: CGFloat
    var accentColor: Color? = nil
    var compact: Bool = false

    @Default(.osdBrightnessSource) private var brightnessSource
    @Default(.osdVolumeSource) private var volumeSource

    var body: some View {
        DraggableProgressBar(value: $value, onChange: write, accentColor: accentColor, compact: compact)
            .disabled(writer == nil)
    }

    private enum Writer {
        case systemVolume
        case systemBrightness
        case betterDisplayBrightness
        case keyboardBacklight
    }

    /// The backend a drag would write to, or `nil` while this value is read-only.
    private var writer: Writer? {
        switch type {
        case .volume:
            // Neither BetterDisplay nor Lunar exposes a volume-write API.
            return volumeSource == .builtin ? .systemVolume : nil
        case .brightness:
            switch brightnessSource {
            case .builtin: return .systemBrightness
            case .betterDisplay:
                // BetterDisplay's values are in its own units and it reports the range on
                // each OSD event, so until one has arrived there is nothing to scale a
                // normalized drag by.
                return BetterDisplayManager.shared.brightnessMaxValue == nil
                    ? nil
                    : .betterDisplayBrightness
            case .lunar: return nil // Lunar reports brightness to us; it has no writer.
            }
        case .backlight:
            return .keyboardBacklight
        case .music, .battery, .download, .mic:
            return nil
        }
    }

    private func write(_ newValue: CGFloat) {
        switch writer {
        case .systemVolume:
            VolumeManager.shared.setAbsolute(Float32(newValue))
        case .systemBrightness:
            BrightnessManager.shared.setAbsolute(value: Float32(newValue))
        case .betterDisplayBrightness:
            // The range lives in BetterDisplayManager, which learned it from BetterDisplay.
            BetterDisplayManager.shared.setBrightness(normalized: Float(newValue))
        case .keyboardBacklight:
            KeyboardBacklightManager.shared.setAbsolute(value: Float32(newValue))
        case nil:
            break
        }
    }
}
