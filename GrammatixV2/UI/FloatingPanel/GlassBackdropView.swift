//
//  GlassBackdropView.swift
//  Grammatix
//
//  An adjustable TINT layer for the floating card. It sits on top of the glass
//  blur (an NSVisualEffectView, masked to the rounded card shape) and adds a
//  semi-opaque, rounded fill: higher opacity = more solid, which keeps the card
//  readable over light/busy backgrounds. The blur itself is handled by the
//  NSVisualEffectView in the panel controller — its blur is clipped to the rounded
//  bounds, so there is never a halo around the card.
//

import AppKit
import QuartzCore

final class GlassBackdropView: NSView {

    var cornerRadius: CGFloat = 18 { didSet { layer?.cornerRadius = cornerRadius } }

    /// Tint solidity: 0 = pure glass (very see-through), 1 = almost solid.
    var tintOpacity: CGFloat = 0.30 { didSet { applyTint() } }

    /// Base lightness of the card: 0 = near-black, 1 = near-white. Lets the user
    /// pick the card colour from dark to light. Default = the original deep grey.
    var shade: CGFloat = 0.13 { didSet { applyTint() } }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        if #available(macOS 10.15, *) { layer?.cornerCurve = .continuous }
        layer?.cornerRadius = cornerRadius
        applyTint()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Re-tint when the user switches between light and dark mode.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTint()
    }

    private func applyTint() {
        // The user's chosen shade drives the base lightness directly (dark → light).
        let base = NSColor(white: shade, alpha: 1)
        layer?.backgroundColor = base.withAlphaComponent(tintOpacity).cgColor
    }
}
