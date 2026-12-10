@testable import CxAudioSDK
import UIKit
import XCTest

final class FullscreenInterstitialLayoutTests: XCTestCase {
    @MainActor
    func testPortraitSizesKeepSlateAndCompanionTogether() {
        for height in [CGFloat(568), 850] {
            let overlay = makeOverlay(companion: true, size: CGSize(width: 390, height: height))
            let slate = overlay.subviews[0].frame
            let companion = overlay.subviews[1].frame

            XCTAssertEqual(slate.width, 390, accuracy: 0.01)
            XCTAssertEqual(slate.height, 390 * 9 / 16, accuracy: 0.01)
            XCTAssertEqual(companion.size, CGSize(width: 300, height: 250))
            XCTAssertEqual(companion.minY - slate.maxY, 20, accuracy: 0.01)
            XCTAssertEqual(slate.union(companion).midY, overlay.bounds.midY, accuracy: 0.01)
        }
    }

    @MainActor
    func testShortViewportScalesCreativesAndKeepsFixedGap() {
        let overlay = makeOverlay(companion: true, size: CGSize(width: 780, height: 320))
        let slate = overlay.subviews[0].frame
        let companion = overlay.subviews[1].frame
        let safeArea = overlay.bounds

        XCTAssertLessThan(slate.width, safeArea.width)
        XCTAssertEqual(slate.width / slate.height, 16.0 / 9.0, accuracy: 0.01)
        XCTAssertEqual(companion.width / companion.height, 300.0 / 250.0, accuracy: 0.01)
        XCTAssertEqual(companion.minY - slate.maxY, 20, accuracy: 0.01)
        XCTAssertEqual(slate.minY, safeArea.minY, accuracy: 0.01)
        XCTAssertEqual(companion.maxY, safeArea.maxY, accuracy: 0.01)
    }

    @MainActor
    func testStandaloneMediaStillFillsOverlay() {
        let overlay = makeOverlay(companion: false, size: CGSize(width: 390, height: 850))
        XCTAssertEqual(overlay.subviews[0].frame, overlay.bounds)
    }

    @MainActor
    private func makeOverlay(companion: Bool, size: CGSize) -> FullscreenInterstitialOverlayView {
        let companionAsset = companion ? VastCompanion(
            staticResourceURL: URL(string: "https://example.com/companion.png")!,
            clickThroughURL: nil,
            width: 300,
            height: 250
        ) : nil
        let overlay = FullscreenInterstitialOverlayView(
            interstitialAd: VastInterstitialAd(mediaFile: nil, audioMediaFile: nil, companion: companionAsset),
            mediaImage: nil,
            companionImage: companion ? UIImage() : nil,
            options: FullscreenInterstitialOptions(showCloseButton: false),
            onCompanionClick: {},
            onVideoStarted: {},
            onVideoProgress: { _, _ in },
            onVideoCompleted: {},
            onDismiss: {}
        )
        overlay.frame.size = size
        overlay.setNeedsLayout()
        overlay.layoutIfNeeded()
        return overlay
    }
}
