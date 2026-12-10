import AVFoundation
import UIKit

private let fullscreenCompanionHeight: CGFloat = 250
private let fullscreenCompanionMaxWidth: CGFloat = 300
private let fullscreenCompanionGap: CGFloat = 20
private let fullscreenSlateAspectRatio: CGFloat = 16.0 / 9.0

public struct FullscreenInterstitialOptions: Equatable {
    public let showCloseButton: Bool
    public let autoPlayVideo: Bool
    public let volume: Float
    public let minDeviceVolume: Float

    public init(
        showCloseButton: Bool = true,
        autoPlayVideo: Bool = true,
        volume: Float = 0.2,
        minDeviceVolume: Float = 0.1
    ) {
        self.showCloseButton = showCloseButton
        self.autoPlayVideo = autoPlayVideo
        self.volume = volume
        self.minDeviceVolume = minDeviceVolume
    }
}

public protocol FullscreenInterstitialHandle: AnyObject {
    var isShowing: Bool { get }

    func dismiss()
}

public protocol FullscreenInterstitialListener: AnyObject {
    func fullscreenInterstitialDidLoad(_ handle: FullscreenInterstitialHandle)

    func fullscreenInterstitialDidStartAudio(_ handle: FullscreenInterstitialHandle)

    func fullscreenInterstitialDidCompleteAudio()

    func fullscreenInterstitialDidComplete()

    func fullscreenInterstitialWasClicked(_ clickThroughURL: URL?)

    func fullscreenInterstitialDidDismiss()

    func fullscreenInterstitialDidFail(_ error: Error)
}

public extension FullscreenInterstitialListener {
    func fullscreenInterstitialDidStartAudio(_ handle: FullscreenInterstitialHandle) {}

    func fullscreenInterstitialDidCompleteAudio() {}

    func fullscreenInterstitialDidComplete() {}
}

public enum CxFullscreenInterstitial {
    @discardableResult
    public static func show(
        from viewController: UIViewController,
        request: VastRequest,
        options: FullscreenInterstitialOptions = FullscreenInterstitialOptions(),
        listener: FullscreenInterstitialListener
    ) -> FullscreenInterstitialHandle {
        let handle = FullscreenInterstitialHandleImpl(listener: listener)

        guard !options.volume.isNaN && options.volume >= 0 && options.volume <= 1 else {
            DispatchQueue.main.async {
                listener.fullscreenInterstitialDidFail(
                    CxAudioError.invalidOption("volume must be between 0.0 and 1.0")
                )
            }
            return handle
        }

        guard !options.minDeviceVolume.isNaN
            && options.minDeviceVolume >= 0
            && options.minDeviceVolume <= 1 else {
            DispatchQueue.main.async {
                listener.fullscreenInterstitialDidFail(
                    CxAudioError.invalidOption("minDeviceVolume must be between 0.0 and 1.0")
                )
            }
            return handle
        }

        guard DeviceVolumeMonitor.isDeviceVolumeAllowed(
            minDeviceVolume: options.minDeviceVolume
        ) else {
            DispatchQueue.main.async {
                listener.fullscreenInterstitialDidFail(CxAudioError.volumeTooLow(options.minDeviceVolume))
            }
            return handle
        }

        VastAdLoader.shared.loadInterstitial(request: request) { result in
            switch result {
            case .success(let interstitialAd):
                loadImages(for: interstitialAd, request: request) { imageResult in
                    DispatchQueue.main.async {
                        guard !handle.isDismissed else {
                            if case .success(let assets) = imageResult {
                                [assets.mediaURL, assets.audioURL].compactMap { $0 }
                                    .forEach { try? FileManager.default.removeItem(at: $0) }
                            }
                            return
                        }

                        switch imageResult {
                        case .success(let assets):
                            let localizedAd = interstitialAd.withLocalMedia(
                                mediaURL: assets.mediaURL,
                                audioURL: assets.audioURL
                            )
                            attachOverlay(
                                from: viewController,
                                interstitialAd: localizedAd,
                                mediaImage: assets.mediaImage,
                                companionImage: assets.companionImage,
                                temporaryMediaURLs: [assets.mediaURL, assets.audioURL].compactMap { $0 },
                                options: options,
                                listener: listener,
                                handle: handle
                            )
                        case .failure(let error):
                            listener.fullscreenInterstitialDidFail(error)
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    listener.fullscreenInterstitialDidFail(error)
                }
            }
        }

        return handle
    }

    private static func attachOverlay(
        from viewController: UIViewController,
        interstitialAd: VastInterstitialAd,
        mediaImage: UIImage?,
        companionImage: UIImage?,
        temporaryMediaURLs: [URL],
        options: FullscreenInterstitialOptions,
        listener: FullscreenInterstitialListener,
        handle: FullscreenInterstitialHandleImpl
    ) {
        guard viewController.isViewLoaded else {
            temporaryMediaURLs.forEach { try? FileManager.default.removeItem(at: $0) }
            listener.fullscreenInterstitialDidFail(CxAudioError.activityUnavailable)
            return
        }

        handle.attach(trackingState: PerAdTrackingState(tracking: interstitialAd.tracking))
        let overlay = FullscreenInterstitialOverlayView(
            interstitialAd: interstitialAd,
            mediaImage: mediaImage,
            companionImage: companionImage,
            options: options,
            onCompanionClick: {
                handle.fireClickTracking()
                listener.fullscreenInterstitialWasClicked(interstitialAd.companion?.clickThroughURL)
                if let clickThroughURL = interstitialAd.companion?.clickThroughURL {
                    if let enforcedURL = try? PrivacyEnforcer.enforce(clickThroughURL, purpose: .clickThrough) {
                        UIApplication.shared.open(enforcedURL)
                    }
                }
            },
            onVideoStarted: {
                handle.notifyAdRendered()
            },
            onVideoProgress: { currentPosition, duration in
                handle.trackProgress(currentPosition: currentPosition, duration: duration)
            },
            onVideoCompleted: {
                handle.completeVideo()
            },
            onDismiss: {
                handle.dismiss()
            }
        )

        overlay.translatesAutoresizingMaskIntoConstraints = false
        viewController.view.addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.leadingAnchor.constraint(equalTo: viewController.view.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: viewController.view.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: viewController.view.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: viewController.view.bottomAnchor)
        ])
        handle.attach(overlay: overlay)
        handle.attach(temporaryMediaURLs: temporaryMediaURLs)
        listener.fullscreenInterstitialDidLoad(handle)
        handle.notifyAdRendered()
        if let audioMediaFile = interstitialAd.audioMediaFile,
           interstitialAd.mediaFile?.isVideo != true {
            let player = AVPlayer(url: audioMediaFile.url)
            player.volume = options.volume
            handle.attach(player: player)
            player.play()
            listener.fullscreenInterstitialDidStartAudio(handle)
        }
    }

    private static func loadImages(
        for interstitialAd: VastInterstitialAd,
        request: VastRequest,
        completion: @escaping (Result<(
            mediaImage: UIImage?, companionImage: UIImage?, mediaURL: URL?, audioURL: URL?
        ), Error>) -> Void
    ) {
        let group = DispatchGroup()
        let lock = NSLock()
        var firstError: Error?
        var mediaImage: UIImage?
        var companionImage: UIImage?
        var mediaURL: URL?
        var audioURL: URL?

        if let mediaFile = interstitialAd.mediaFile, mediaFile.isImage {
            group.enter()
            VastAdLoader.shared.loadImage(url: mediaFile.url, request: request) { result in
                lock.lock()
                defer {
                    lock.unlock()
                    group.leave()
                }

                switch result {
                case .success(let image):
                    mediaImage = image
                case .failure(let error):
                    firstError = firstError ?? error
                }
            }
        }

        if let companion = interstitialAd.companion {
            group.enter()
            VastAdLoader.shared.loadImage(url: companion.staticResourceURL, request: request) { result in
                lock.lock()
                defer {
                    lock.unlock()
                    group.leave()
                }

                switch result {
                case .success(let image):
                    companionImage = image
                case .failure(let error):
                    firstError = firstError ?? error
                }
            }
        }

        if let mediaFile = interstitialAd.mediaFile, !mediaFile.isImage {
            group.enter()
            VastAdLoader.shared.loadMedia(url: mediaFile.url, request: request) { result in
                lock.lock()
                defer { lock.unlock(); group.leave() }
                switch result {
                case .success(let url): mediaURL = url
                case .failure(let error): firstError = firstError ?? error
                }
            }
        }

        if let audioMediaFile = interstitialAd.audioMediaFile,
           interstitialAd.mediaFile?.isVideo != true {
            group.enter()
            VastAdLoader.shared.loadMedia(url: audioMediaFile.url, request: request) { result in
                lock.lock()
                defer { lock.unlock(); group.leave() }
                switch result {
                case .success(let url): audioURL = url
                case .failure(let error): firstError = firstError ?? error
                }
            }
        }

        group.notify(queue: .global()) {
            if let firstError {
                [mediaURL, audioURL].compactMap { $0 }.forEach { try? FileManager.default.removeItem(at: $0) }
                completion(.failure(firstError))
            } else {
                completion(.success((mediaImage, companionImage, mediaURL, audioURL)))
            }
        }
    }
}

private final class FullscreenInterstitialHandleImpl: FullscreenInterstitialHandle {
    private let listener: FullscreenInterstitialListener
    private weak var overlay: FullscreenInterstitialOverlayView?
    private var player: AVPlayer?
    private var completionObserver: NSObjectProtocol?
    private var progressObserver: Any?
    private var trackingState: PerAdTrackingState?
    private var temporaryMediaURLs: [URL] = []
    private(set) var isDismissed = false
    private var completed = false
    private var failed = false
    private var rendered = false

    init(listener: FullscreenInterstitialListener) {
        self.listener = listener
    }

    var isShowing: Bool {
        overlay?.superview != nil && !isInactive
    }

    private var isInactive: Bool {
        isDismissed || completed || failed
    }

    func dismiss() {
        guard !isInactive else {
            return
        }

        isDismissed = true
        releasePlayer()
        overlay?.dismiss()
        cleanTemporaryMedia()
        listener.fullscreenInterstitialDidDismiss()
    }

    func attach(overlay: FullscreenInterstitialOverlayView) {
        guard !isInactive else {
            overlay.removeFromSuperview()
            return
        }
        self.overlay = overlay
    }

    func attach(trackingState: PerAdTrackingState) {
        self.trackingState = trackingState
    }

    func attach(temporaryMediaURLs: [URL]) {
        self.temporaryMediaURLs = temporaryMediaURLs
    }

    func attach(player: AVPlayer) {
        guard !isInactive else {
            player.pause()
            return
        }

        self.player = player
        completionObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem,
            queue: .main
        ) { [weak self] _ in
            self?.completeAudio()
        }
        progressObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            self?.trackAudioProgress(time)
        }
    }

    func notifyAdRendered() {
        guard !isInactive, !rendered else {
            return
        }

        rendered = true
        trackingState?.fireImpression()
        trackingState?.fireStart()
    }

    func fireClickTracking() {
        trackingState?.fireClick()
    }

    func trackProgress(currentPosition: TimeInterval, duration: TimeInterval) {
        trackingState?.fireProgress(currentPosition: currentPosition, duration: duration)
    }

    func completeVideo() {
        guard !isInactive else {
            return
        }
        completed = true
        trackingState?.fireComplete()
        listener.fullscreenInterstitialDidComplete()
        overlay?.dismiss()
        cleanTemporaryMedia()
        listener.fullscreenInterstitialDidDismiss()
    }

    private func completeAudio() {
        guard !isInactive else {
            return
        }

        completed = true
        trackingState?.fireComplete()
        releasePlayer()
        listener.fullscreenInterstitialDidCompleteAudio()
        listener.fullscreenInterstitialDidComplete()
        overlay?.dismiss()
        cleanTemporaryMedia()
        listener.fullscreenInterstitialDidDismiss()
    }

    private func trackAudioProgress(_ time: CMTime) {
        guard !isInactive,
              let duration = player?.currentItem?.duration.seconds,
              duration.isFinite,
              duration > 0,
              time.seconds.isFinite else {
            return
        }
        trackingState?.fireProgress(currentPosition: time.seconds, duration: duration)
    }

    private func releasePlayer() {
        if let progressObserver, let player {
            player.removeTimeObserver(progressObserver)
            self.progressObserver = nil
        }

        player?.pause()
        player = nil

        if let completionObserver {
            NotificationCenter.default.removeObserver(completionObserver)
            self.completionObserver = nil
        }
    }

    private func cleanTemporaryMedia() {
        temporaryMediaURLs.forEach { try? FileManager.default.removeItem(at: $0) }
        temporaryMediaURLs.removeAll()
    }

}

final class FullscreenInterstitialOverlayView: UIView {
    private let onCompanionClick: () -> Void
    private let onVideoStarted: () -> Void
    private let onVideoProgress: (TimeInterval, TimeInterval) -> Void
    private let onVideoCompleted: () -> Void
    private let onDismiss: () -> Void
    private var player: AVPlayer?
    private var progressObserver: Any?
    private var completionObserver: NSObjectProtocol?
    private var mediaView: UIView?
    private var companionView: UIImageView?

    init(
        interstitialAd: VastInterstitialAd,
        mediaImage: UIImage?,
        companionImage: UIImage?,
        options: FullscreenInterstitialOptions,
        onCompanionClick: @escaping () -> Void,
        onVideoStarted: @escaping () -> Void,
        onVideoProgress: @escaping (TimeInterval, TimeInterval) -> Void,
        onVideoCompleted: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.onCompanionClick = onCompanionClick
        self.onVideoStarted = onVideoStarted
        self.onVideoProgress = onVideoProgress
        self.onVideoCompleted = onVideoCompleted
        self.onDismiss = onDismiss

        super.init(frame: .zero)

        backgroundColor = .black
        accessibilityLabel = "Advertisement"
        isAccessibilityElement = true

        let mediaView = makeMediaView(
            mediaFile: interstitialAd.mediaFile,
            mediaImage: mediaImage,
            autoPlayVideo: options.autoPlayVideo
        )
        self.mediaView = mediaView
        addSubview(mediaView)

        if let companionImage, interstitialAd.companion != nil {
            let companionView = UIImageView(image: companionImage)
            companionView.contentMode = .scaleAspectFit
            companionView.isUserInteractionEnabled = true
            companionView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleCompanionClick)))
            self.companionView = companionView
            addSubview(companionView)
        }

        if options.showCloseButton {
            let closeButton = UIButton(type: .system)
            closeButton.setTitle("×", for: .normal)
            closeButton.tintColor = .white
            closeButton.titleLabel?.font = .systemFont(ofSize: 32, weight: .regular)
            closeButton.accessibilityLabel = "Close advertisement"
            closeButton.translatesAutoresizingMaskIntoConstraints = false
            closeButton.addTarget(self, action: #selector(handleDismiss), for: .touchUpInside)
            addSubview(closeButton)

            NSLayoutConstraint.activate([
                closeButton.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8),
                closeButton.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -12),
                closeButton.widthAnchor.constraint(equalToConstant: 48),
                closeButton.heightAnchor.constraint(equalToConstant: 48)
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let companionView else {
            mediaView?.frame = bounds
            return
        }

        let safeFrame = bounds.inset(by: safeAreaInsets)
        let slateHeight = safeFrame.width / fullscreenSlateAspectRatio
        let companionWidth = min(safeFrame.width, fullscreenCompanionMaxWidth)
        let companionHeight = companionWidth * fullscreenCompanionHeight / fullscreenCompanionMaxWidth
        let gap = min(fullscreenCompanionGap, safeFrame.height)
        let creativeHeight = slateHeight + companionHeight
        let scale = creativeHeight > 0 ? min(1, (safeFrame.height - gap) / creativeHeight) : 0
        let slateSize = CGSize(width: safeFrame.width * scale, height: slateHeight * scale)
        let companionSize = CGSize(width: companionWidth * scale, height: companionHeight * scale)
        let stackTop = safeFrame.midY - (slateSize.height + gap + companionSize.height) / 2

        mediaView?.frame = CGRect(
            x: safeFrame.midX - slateSize.width / 2,
            y: stackTop,
            width: slateSize.width,
            height: slateSize.height
        )
        companionView.frame = CGRect(
            x: safeFrame.midX - companionSize.width / 2,
            y: stackTop + slateSize.height + gap,
            width: companionSize.width,
            height: companionSize.height
        )
    }

    private func makeMediaView(
        mediaFile: VastMediaFile?,
        mediaImage: UIImage?,
        autoPlayVideo: Bool
    ) -> UIView {
        if let mediaFile, mediaFile.isImage, let mediaImage {
            let imageView = UIImageView(image: mediaImage)
            imageView.contentMode = .scaleAspectFit
            imageView.backgroundColor = .black
            return imageView
        }

        if let mediaFile, mediaFile.isVideo {
            let player = AVPlayer(url: mediaFile.url)
            let videoContainer = VideoPlayerView(player: player)
            self.player = player
            completionObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: player.currentItem,
                queue: .main
            ) { [weak self] _ in
                self?.onVideoCompleted()
            }
            progressObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                queue: .main
            ) { [weak self, weak player] time in
                guard let self,
                      let duration = player?.currentItem?.duration.seconds,
                      duration.isFinite,
                      duration > 0,
                      time.seconds.isFinite else {
                    return
                }
                self.onVideoProgress(time.seconds, duration)
            }

            if autoPlayVideo {
                player.play()
                onVideoStarted()
            }

            return videoContainer
        }

        let label = UILabel()
        label.text = "Advertisement"
        label.textAlignment = .center
        label.textColor = .white
        label.backgroundColor = .black
        return label
    }

    @objc private func handleCompanionClick() {
        onCompanionClick()
    }

    @objc private func handleDismiss() {
        onDismiss()
    }

    func dismiss() {
        releaseVideoPlayer()
        removeFromSuperview()
    }

    private func releaseVideoPlayer() {
        if let progressObserver, let player {
            player.removeTimeObserver(progressObserver)
            self.progressObserver = nil
        }
        if let completionObserver {
            NotificationCenter.default.removeObserver(completionObserver)
            self.completionObserver = nil
        }
        player?.pause()
        player = nil
    }

    deinit {
        releaseVideoPlayer()
    }
}

private final class VideoPlayerView: UIView {
    private let videoLayer: AVPlayerLayer

    init(player: AVPlayer) {
        self.videoLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        backgroundColor = .black
        videoLayer.videoGravity = .resizeAspect
        layer.addSublayer(videoLayer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        videoLayer.frame = bounds
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }
}
