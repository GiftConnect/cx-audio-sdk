package com.cx.audio.android.internal;

import android.annotation.TargetApi;
import android.annotation.SuppressLint;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewParent;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.TextView;
import android.widget.VideoView;

import com.cx.audio.android.FullscreenInterstitialOptions;


public final class FullscreenInterstitialOverlayView extends FrameLayout {
    private static final int COMPANION_HEIGHT_DP = 250;
    private static final int COMPANION_MAX_WIDTH_DP = 300;
    private static final int COMPANION_GAP_DP = 20;
    private static final float SLATE_ASPECT_RATIO = 16f / 9f;
    private static final int CLOSE_BUTTON_MARGIN_DP = 12;
    private Runnable onDismissListener;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private Runnable videoProgressRunnable;
    private View closeButton;
    private FrameLayout slateContainer;
    private ImageView companionImage;
    private final Rect windowInsets = new Rect();
    private final Rect measuredSafeInsets = new Rect();
    private final int[] positionInWindow = new int[2];

    public FullscreenInterstitialOverlayView(Context context) {
        super(context);
        setClickable(true);
        setFocusable(true);
        setBackgroundColor(Color.BLACK);
        setContentDescription("Advertisement");
    }

    public void bind(
            VastInterstitialAd interstitialAd,
            Bitmap mediaBitmap,
            Bitmap companionBitmap,
            FullscreenInterstitialOptions options,
            String userAgent,
            OnClickListener companionClickListener,
            VideoPlaybackListener videoPlaybackListener) {
        removeAllViews();
        mainHandler.removeCallbacksAndMessages(null);
        videoProgressRunnable = null;
        closeButton = null;
        companionImage = null;

        View mediaView = createMediaView(
                interstitialAd.getMediaFile(),
                mediaBitmap,
                options,
                userAgent,
                videoPlaybackListener);
        slateContainer = new FrameLayout(getContext());
        slateContainer.addView(mediaView, new LayoutParams(
                LayoutParams.MATCH_PARENT,
                LayoutParams.MATCH_PARENT,
                Gravity.CENTER));
        addView(slateContainer, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        if (interstitialAd.getCompanion() != null && companionBitmap != null) {
            companionImage = new ImageView(getContext());
            companionImage.setImageBitmap(companionBitmap);
            companionImage.setScaleType(ImageView.ScaleType.FIT_CENTER);
            companionImage.setOnClickListener(companionClickListener);
            companionImage.setClickable(true);
            addView(companionImage, new LayoutParams(0, 0));
        }

        if (options.shouldShowCloseButton()) {
            ImageButton button = new ImageButton(getContext());
            button.setBackgroundColor(Color.TRANSPARENT);
            button.setColorFilter(Color.WHITE);
            button.setContentDescription("Close advertisement");
            button.setImageDrawable(new CloseIconDrawable(Color.WHITE, dp(22), dp(2)));
            button.setOnClickListener(view -> dismissFromUserAction());

            LayoutParams closeParams = new LayoutParams(dp(48), dp(48));
            closeParams.gravity = Gravity.TOP | Gravity.RIGHT;
            addView(button, closeParams);
            closeButton = button;
        }
        applySafeInsets(getRootWindowInsets());
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        // The overlay is attached to android.R.id.content, which spans behind the
        // system bars in edge-to-edge hosts. Read insets from the window directly so
        // the creative and close button stay inside the safe area even if a sibling view consumed the insets.
        applySafeInsets(getRootWindowInsets());
        requestApplyInsets();
    }

    @Override
    public WindowInsets onApplyWindowInsets(WindowInsets insets) {
        WindowInsets rootInsets = getRootWindowInsets();
        applySafeInsets(rootInsets != null ? rootInsets : insets);
        return super.onApplyWindowInsets(insets);
    }

    private void applySafeInsets(WindowInsets insets) {
        if (insets == null) {
            return;
        }

        Rect updated;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            updated = visibleSafeInsets(insets);
        } else {
            updated = new Rect(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                    insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
        }

        if (!windowInsets.equals(updated)) {
            windowInsets.set(updated);
            requestLayout();
        }
    }

    @TargetApi(Build.VERSION_CODES.R)
    private static Rect visibleSafeInsets(WindowInsets insets) {
        android.graphics.Insets safe = insets.getInsets(
                WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
        return new Rect(safe.left, safe.top, safe.right, safe.bottom);
    }

    @Override
    protected void onMeasure(int widthMeasureSpec, int heightMeasureSpec) {
        int width = MeasureSpec.getSize(widthMeasureSpec);
        int height = MeasureSpec.getSize(heightMeasureSpec);
        Rect safeInsets = insetsWithinOverlay(width, height);
        measuredSafeInsets.set(safeInsets);
        if (closeButton != null) {
            int margin = dp(CLOSE_BUTTON_MARGIN_DP);
            LayoutParams params = (LayoutParams) closeButton.getLayoutParams();
            params.topMargin = margin + safeInsets.top;
            params.rightMargin = margin + safeInsets.right;
        }
        if (companionImage != null) {
            int safeWidth = Math.max(0, width - safeInsets.left - safeInsets.right);
            int safeHeight = Math.max(0, height - safeInsets.top - safeInsets.bottom);
            float slateHeight = safeWidth / SLATE_ASPECT_RATIO;
            int companionWidth = Math.min(safeWidth, dp(COMPANION_MAX_WIDTH_DP));
            float companionHeight = companionWidth * (float) COMPANION_HEIGHT_DP / COMPANION_MAX_WIDTH_DP;
            int gap = Math.min(dp(COMPANION_GAP_DP), safeHeight);
            float creativeHeight = slateHeight + companionHeight;
            float scale = creativeHeight > 0 ? Math.min(1f, (safeHeight - gap) / creativeHeight) : 0;

            int scaledSlateHeight = (int) (slateHeight * scale);
            int scaledCompanionHeight = (int) (companionHeight * scale);
            int stackHeight = scaledSlateHeight + gap + scaledCompanionHeight;
            int stackTop = safeInsets.top + (safeHeight - stackHeight) / 2;
            int center = safeInsets.left + safeWidth / 2;

            placeCreative(slateContainer, (int) (safeWidth * scale), scaledSlateHeight, center, stackTop);
            placeCreative(companionImage, (int) (companionWidth * scale), scaledCompanionHeight, center,
                    stackTop + scaledSlateHeight + gap);
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec);
    }

    @Override
    protected void onLayout(boolean changed, int left, int top, int right, int bottom) {
        super.onLayout(changed, left, top, right, bottom);
        // The first measurement may run before the host positions its content.
        if (changed && !measuredSafeInsets.equals(insetsWithinOverlay(getWidth(), getHeight()))) {
            post(this::requestLayout);
        }
    }

    private Rect insetsWithinOverlay(int width, int height) {
        View root = getRootView();
        int windowWidth = Math.max(width, root.getMeasuredWidth());
        int windowHeight = Math.max(height, root.getMeasuredHeight());
        // The host may have already inset its content from the system bars.
        getLocationInWindow(positionInWindow);
        int left = positionInWindow[0];
        int top = positionInWindow[1];
        return new Rect(
                Math.max(0, windowInsets.left - left),
                Math.max(0, windowInsets.top - top),
                Math.max(0, left + width - (windowWidth - windowInsets.right)),
                Math.max(0, top + height - (windowHeight - windowInsets.bottom)));
    }

    private void placeCreative(View view, int width, int height, int center, int top) {
        LayoutParams params = (LayoutParams) view.getLayoutParams();
        params.gravity = Gravity.TOP | Gravity.LEFT;
        params.width = width;
        params.height = height;
        params.leftMargin = center - width / 2;
        params.topMargin = top;
    }

    public void setOnDismissListener(Runnable onDismissListener) {
        this.onDismissListener = onDismissListener;
    }

    @SuppressLint("SetTextI18n")
    private View createMediaView(
            VastMediaFile mediaFile,
            Bitmap mediaBitmap,
            FullscreenInterstitialOptions options,
            String userAgent,
            VideoPlaybackListener videoPlaybackListener) {
        if (mediaFile != null && mediaBitmap != null && mediaFile.isImage()) {
            ImageView imageView = new ImageView(getContext());
            imageView.setImageBitmap(mediaBitmap);
            imageView.setAdjustViewBounds(true);
            imageView.setScaleType(ImageView.ScaleType.FIT_CENTER);
            imageView.setBackgroundColor(Color.BLACK);
            return imageView;
        }

        if (mediaFile != null && mediaFile.isVideo()) {
            VideoView videoView = new VideoView(getContext());
            // VideoView renders decoded frames on a SurfaceView. An opaque background on
            // the VideoView can be composited above that surface on emulators (and some
            // devices), leaving audio playing behind a permanently black rectangle.
            // The fullscreen overlay already supplies the desired black letterbox color.
            videoView.setBackgroundColor(Color.TRANSPARENT);
            videoView.setZOrderMediaOverlay(true);
            videoView.setVideoURI(
                    Uri.parse(mediaFile.getUrl()),
                    ClientUserAgent.headers(userAgent));
            if (options.shouldAutoPlayVideo()) {
                videoView.setOnPreparedListener(player -> {
                    videoView.setBackgroundColor(Color.TRANSPARENT);
                    videoView.start();
                    if (videoPlaybackListener != null) {
                        videoPlaybackListener.onVideoStarted();
                        scheduleVideoProgress(videoView, videoPlaybackListener);
                    }
                });
            }
            videoView.setOnCompletionListener(player -> {
                mainHandler.removeCallbacksAndMessages(null);
                if (videoPlaybackListener != null) {
                    videoPlaybackListener.onVideoCompleted();
                }
            });
            videoView.setOnErrorListener((player, what, extra) -> {
                mainHandler.removeCallbacksAndMessages(null);
                if (videoPlaybackListener != null) {
                    videoPlaybackListener.onVideoError(what, extra);
                }
                return true;
            });
            return videoView;
        }

        TextView slateView = new TextView(getContext());
        slateView.setGravity(Gravity.CENTER);
        slateView.setTextColor(Color.WHITE);
        slateView.setTextSize(18);
        slateView.setText("Advertisement");
        slateView.setBackgroundColor(Color.BLACK);
        return slateView;
    }

    private void dismissFromUserAction() {
        mainHandler.removeCallbacksAndMessages(null);
        ViewParent parent = getParent();
        if (parent instanceof ViewGroup) {
            ((ViewGroup) parent).removeView(this);
        }
        if (onDismissListener != null) {
            onDismissListener.run();
        }
    }

    private int dp(int value) {
        float density = getResources().getDisplayMetrics().density;
        return Math.round(value * density);
    }

    private void scheduleVideoProgress(VideoView videoView, VideoPlaybackListener listener) {
        mainHandler.removeCallbacksAndMessages(null);
        videoProgressRunnable = new Runnable() {
            @Override
            public void run() {
                if (videoView.getParent() == null) {
                    return;
                }
                listener.onVideoProgress(videoView.getCurrentPosition(), videoView.getDuration());
                mainHandler.postDelayed(this, 500);
            }
        };
        mainHandler.post(videoProgressRunnable);
    }

    @Override
    protected void onDetachedFromWindow() {
        mainHandler.removeCallbacksAndMessages(null);
        super.onDetachedFromWindow();
    }

    public interface VideoPlaybackListener {
        void onVideoStarted();

        void onVideoProgress(int currentPositionMs, int durationMs);

        void onVideoCompleted();

        void onVideoError(int what, int extra);
    }
}
