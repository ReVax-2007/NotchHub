import CoreGraphics
import Testing
@testable import NotchHub

struct NotchGeometryTests {
    @Test func hardwareNotchSitsBetweenAuxiliaryAreas() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: 662, rightAreaWidth: 662,
                                      safeAreaTop: 32, menuBarHeight: 24)
        #expect(g.hasHardwareNotch)
        #expect(g.notchRect == CGRect(x: 662, y: 950, width: 188, height: 32))
    }

    @Test func externalDisplayGetsCentredPill() {
        let screen = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let g = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: nil, rightAreaWidth: nil,
                                      safeAreaTop: 0, menuBarHeight: 25)
        #expect(!g.hasHardwareNotch)
        #expect(g.notchRect.midX == screen.midX)
        #expect(g.notchRect.maxY == screen.maxY)
        #expect(g.notchRect.height == 32)
        #expect(g.notchRect.width == NotchGeometry.fallbackWidth)
    }

    @Test func zeroSafeAreaMeansNoNotchEvenWithAreas() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: 662, rightAreaWidth: 662,
                                      safeAreaTop: 0, menuBarHeight: 24)
        #expect(!g.hasHardwareNotch)
    }

    @Test func panelFrameIsTopCentredAndClampedToScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: 662, rightAreaWidth: 662,
                                      safeAreaTop: 32, menuBarHeight: 24)
        let frame = g.panelFrame(contentSize: CGSize(width: 700, height: 340), screenFrame: screen)
        #expect(frame.maxY == screen.maxY)
        #expect(abs(frame.midX - g.notchRect.midX) < 0.5)
        #expect(frame.width >= 700)
        #expect(frame.height >= 340)

        let narrow = CGRect(x: 0, y: 0, width: 600, height: 400)
        let g2 = NotchGeometry.compute(screenFrame: narrow, leftAreaWidth: nil, rightAreaWidth: nil,
                                       safeAreaTop: 0, menuBarHeight: 24)
        let f2 = g2.panelFrame(contentSize: CGSize(width: 700, height: 340), screenFrame: narrow)
        #expect(f2.minX >= narrow.minX)
        #expect(f2.maxX <= narrow.maxX + 0.5)
    }

    @Test func hitRectGrowsDownwardFromTopEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let g = NotchGeometry.compute(screenFrame: screen, leftAreaWidth: 662, rightAreaWidth: 662,
                                      safeAreaTop: 32, menuBarHeight: 24)
        let r = g.screenRect(forShapeSize: CGSize(width: 640, height: 300))
        #expect(r.maxY == screen.maxY)
        #expect(r.minY == screen.maxY - 300)
        #expect(r.midX == g.notchRect.midX)
    }
}
