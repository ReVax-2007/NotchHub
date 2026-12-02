import AppKit

/// Where the notch is on one screen, in global AppKit coordinates (origin bottom-left).
struct NotchGeometry: Equatable {
    static let fallbackWidth: CGFloat = 200
    static let fallbackHeight: CGFloat = 32
    /// Room around the expanded shape so its shadow is never clipped by the panel edge.
    static let shadowMargin: CGFloat = 40

    let notchRect: CGRect
    let hasHardwareNotch: Bool

    /// The notch is the gap between the two auxiliary top areas. Without a safe-area inset
    /// there is no notch, so a pill of fixed size is centred on the top edge instead.
    static func compute(screenFrame: CGRect, leftAreaWidth: CGFloat?, rightAreaWidth: CGFloat?,
                        safeAreaTop: CGFloat, menuBarHeight: CGFloat) -> NotchGeometry {
        if let left = leftAreaWidth, let right = rightAreaWidth, safeAreaTop > 0 {
            let width = screenFrame.width - left - right
            if width > 0 {
                return NotchGeometry(
                    notchRect: CGRect(x: screenFrame.minX + left, y: screenFrame.maxY - safeAreaTop,
                                      width: width, height: safeAreaTop),
                    hasHardwareNotch: true)
            }
        }
        let height = max(menuBarHeight, fallbackHeight)
        return NotchGeometry(
            notchRect: CGRect(x: screenFrame.midX - fallbackWidth / 2, y: screenFrame.maxY - height,
                              width: fallbackWidth, height: height),
            hasHardwareNotch: false)
    }

    static func forScreen(_ screen: NSScreen) -> NotchGeometry {
        compute(screenFrame: screen.frame,
                leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
                rightAreaWidth: screen.auxiliaryTopRightArea?.width,
                safeAreaTop: screen.safeAreaInsets.top,
                menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY)
    }

    /// The panel never resizes: it is sized once for the largest shape (plus shadow margin) and
    /// the SwiftUI shape morphs inside it. That keeps the animation on the GPU and free of
    /// window-server frame jitter or clipping.
    func panelFrame(contentSize: CGSize, screenFrame: CGRect) -> CGRect {
        let width = min(max(contentSize.width, notchRect.width) + Self.shadowMargin * 2, screenFrame.width)
        let height = contentSize.height + Self.shadowMargin
        let x = min(max(notchRect.midX - width / 2, screenFrame.minX), screenFrame.maxX - width)
        return CGRect(x: x, y: screenFrame.maxY - height, width: width, height: height)
    }

    /// Screen-space rect of a shape of `size` hanging from the top edge, centred on the notch.
    func screenRect(forShapeSize size: CGSize) -> CGRect {
        CGRect(x: notchRect.midX - size.width / 2, y: notchRect.maxY - size.height,
               width: size.width, height: size.height)
    }
}
