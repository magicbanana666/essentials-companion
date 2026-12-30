package be.vanhulle.essentialscompanion;

import android.accessibilityservice.AccessibilityService;
import android.accessibilityservice.AccessibilityServiceInfo;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.PixelFormat;
import android.graphics.Point;
import android.graphics.RectF;
import android.hardware.display.DisplayManager;
import android.os.Handler;
import android.os.Looper;
import android.view.Display;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.view.accessibility.AccessibilityEvent;
import android.view.inputmethod.InputMethodManager;
import android.webkit.WebView;
import android.widget.FrameLayout;

import java.io.File;

/**
 * Shows the companion while a game is in front and hides it when you leave.
 *
 * Two modes:
 *  - dual: fills the second screen
 *  - single: a small Poké Ball on the game screen, tap it to slide the companion in or
 *    out. Holding SELECT does the same if that's turned on.
 *
 * These are accessibility overlays and not an activity, because an activity takes the
 * focus and then the controller stops working in the game. The overlay only takes focus
 * while you type in a text field.
 *
 * The plugin in the game keeps DualScreen/alive.txt fresh, that's how we know which game
 * is running. We only look at package and class names of windows, not at what's on screen.
 */
public class GameWatcherService extends AccessibilityService {
    static final String RUNTIME_PKG = "cyou.joiplay.runtime.rpgmaker";
    static final String FIREASH3D_PKG = "be.vanhulle.fireash3d";
    static final long ALIVE_FRESH_MS = 4_000;
    static final long WAIT_FOR_GAME_MS = 90_000;
    static final long HIDE_DELAY_MS = 1_500;
    static final long SELECT_HOLD_MS = 600;
    static final int BUBBLE_DP = 48;

    static volatile GameWatcherService instance;

    final Handler handler = new Handler(Looper.getMainLooper());
    boolean gameOnTop = false;
    long gameOnTopSince = 0;
    boolean polling = false;

    // dual mode
    WebView overlay;
    WindowManager overlayWm;
    WindowManager.LayoutParams overlayLp;

    // single mode
    BallView bubble;
    WindowManager.LayoutParams bubbleLp;
    WindowManager mainWm;
    Context mainCtx;
    FrameLayout panel;            // window root, holds panelWeb
    WebView panelWeb;             // kept while the game runs, so the page keeps its state between toggles
    WindowManager.LayoutParams panelLp;
    boolean panelOpen = false;
    boolean keyFilterOn = false;

    /**
     * After sleep the overlay sometimes got the size of the main screen (1920 wide), so the
     * page looked zoomed in. That's why it gets the exact size of the second screen, checked
     * again on every display change, and is rebuilt if it's still wrong.
     * In single mode this resizes the panel and keeps the button on screen.
     */
    final DisplayManager.DisplayListener displayListener = new DisplayManager.DisplayListener() {
        @Override public void onDisplayAdded(int id) { }
        @Override public void onDisplayRemoved(int id) { scheduleSizeCheck(); }
        @Override public void onDisplayChanged(int id) { scheduleSizeCheck(); }
    };
    boolean listening = false;

    void scheduleSizeCheck() {
        handler.removeCallbacks(sizeCheck);
        handler.postDelayed(sizeCheck, 300);
    }

    static Point realSize(Display d) {
        Point p = new Point();
        d.getRealSize(p);
        return p;
    }

    final Runnable sizeCheck = () -> {
        if (bubble != null) { layoutSingle(); return; }
        if (overlay == null) return;
        Display d = secondDisplay();
        if (d == null) { hideCompanion(); return; }
        Point p = realSize(d);
        if (overlayLp.width != p.x || overlayLp.height != p.y) {
            overlayLp.width = p.x;
            overlayLp.height = p.y;
            try { overlayWm.updateViewLayout(overlay, overlayLp); } catch (Exception ignored) { }
        }
        handler.postDelayed(() -> {
            if (overlay == null) return;
            int w = overlay.getWidth(), h = overlay.getHeight();
            if (w > 0 && h > 0 && (w != p.x || h != p.y)) { hideOverlay(); showOverlay(); }
        }, 500);
    };

    /** True while the companion is on the second screen. */
    static boolean overlayShown() {
        GameWatcherService s = instance;
        return s != null && s.overlay != null;
    }

    /** Called from the settings page, on any thread. */
    static void settingsChanged(boolean modeChanged) {
        GameWatcherService s = instance;
        if (s == null) return;
        s.handler.post(() -> {
            if (modeChanged) {
                boolean wasShown = s.shown();
                s.hideCompanion();
                if (wasShown) s.showCompanion();
            } else if (s.bubble != null) {
                s.layoutSingle();
                s.updateKeyFilter();
            }
        });
    }

    static void closePanel() {
        GameWatcherService s = instance;
        if (s != null) s.handler.post(() -> s.setPanelOpen(false));
    }

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        instance = this;
        updateKeyFilter();
        // after an app update we get no window event while the game keeps running, so check here
        handler.postDelayed(() -> {
            if (shown() || CompanionWeb.runningGame(ALIVE_FRESH_MS, Long.MAX_VALUE) == null) return;
            gameOnTop = true;
            gameOnTopSince = System.currentTimeMillis();
            startPolling();
        }, 1500);
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {
        if (event == null || event.getEventType() != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return;
        if (event.getDisplayId() != Display.DEFAULT_DISPLAY) return;          // only the main (top) screen
        CharSequence pkgCs = event.getPackageName();
        if (pkgCs == null) return;
        String pkg = pkgCs.toString();
        if (ignored(pkg, event.getClassName())) return;

        if (RUNTIME_PKG.equals(pkg) || FIREASH3D_PKG.equals(pkg)) {
            if (!gameOnTop) { gameOnTop = true; gameOnTopSince = System.currentTimeMillis(); }
            handler.removeCallbacks(hideCheck);
            startPolling();
        } else {
            gameOnTop = false;
            handler.removeCallbacks(hideCheck);
            handler.postDelayed(hideCheck, HIDE_DELAY_MS);
        }
    }

    /** Overlays, keyboards, system UI and our own windows don't count as another app. */
    boolean ignored(String pkg, CharSequence cls) {
        if (pkg.equals(getPackageName())) {
            // in single mode our own activity opens on top of the game
            return !(cls != null && cls.toString().endsWith(".MainActivity") && CompanionWeb.singleScreen(this));
        }
        if (pkg.equals("android") || pkg.startsWith("com.android.systemui")) return true;
        if (pkg.contains("inputmethod") || pkg.contains("keyboard")) return true;
        if (cls != null) {
            String c = cls.toString();
            if (c.contains("Dialog") || c.contains("Toast") || c.contains("PopupWindow") || c.startsWith("android.widget")) return true;
        }
        return false;
    }

    final Runnable hideCheck = () -> { if (!gameOnTop) hideCompanion(); };

    void startPolling() {
        if (polling) return;
        polling = true;
        handler.post(pollTask);
    }

    final Runnable pollTask = new Runnable() {
        @Override public void run() {
            if (!gameOnTop || shown()) { polling = false; return; }
            File game = CompanionWeb.runningGame(ALIVE_FRESH_MS, gameOnTopSince - 5_000);
            if (game != null) { polling = false; CompanionWeb.useGame(GameWatcherService.this, game); showCompanion(); return; }
            if (System.currentTimeMillis() - gameOnTopSince > WAIT_FOR_GAME_MS) { polling = false; return; }
            handler.postDelayed(this, 1000);
        }
    };

    Display secondDisplay() { return CompanionWeb.secondDisplay(this); }

    /**
     * The app draws at the speed of the main screen (120 Hz on the Thor). If the second screen
     * runs at 60 Hz, scrolling judders even though no frame is late. So ask that screen for
     * its fastest mode while we're on it.
     */
    static int fastestMode(Display d) {
        try {
            Display.Mode cur = d.getMode(), best = cur;
            for (Display.Mode m : d.getSupportedModes()) {
                if (m.getPhysicalWidth() == cur.getPhysicalWidth() && m.getPhysicalHeight() == cur.getPhysicalHeight()
                        && m.getRefreshRate() > best.getRefreshRate()) best = m;
            }
            return best.getModeId();
        } catch (Exception e) {
            return 0;
        }
    }

    boolean shown() { return overlay != null || bubble != null; }

    void showCompanion() {
        if (shown()) return;
        if (CompanionWeb.singleScreen(this)) showSingle(); else showOverlay();
        if (shown()) {
            if (!listening) {
                ((DisplayManager) getSystemService(Context.DISPLAY_SERVICE)).registerDisplayListener(displayListener, handler);
                listening = true;
            }
        }
        updateKeyFilter();
    }

    void hideCompanion() {
        handler.removeCallbacks(sizeCheck);
        if (listening) {
            try { ((DisplayManager) getSystemService(Context.DISPLAY_SERVICE)).unregisterDisplayListener(displayListener); } catch (Exception ignored) { }
            listening = false;
        }
        hideOverlay();
        hideSingle();
        updateKeyFilter();
    }

    // dual mode

    void showOverlay() {
        if (overlay != null) return;
        Display d = secondDisplay();
        if (d == null) return;
        try {
            MainActivity.closeIfOpen();
            Context dc = createDisplayContext(d);
            overlayWm = (WindowManager) dc.getSystemService(Context.WINDOW_SERVICE);
            overlayLp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED
                            | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                            | WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON,
                    PixelFormat.OPAQUE);
            Point size = realSize(d);
            overlayLp.width = size.x;
            overlayLp.height = size.y;
            overlayLp.setTitle("Essentials Companion");
            overlayLp.preferredDisplayModeId = fastestMode(d);
            overlay = CompanionWeb.create(dc, this::setOverlayFocusable);
            watchFocus(overlay);
            overlayWm.addView(overlay, overlayLp);
        } catch (Exception e) {
            destroyWeb(overlayWm, overlay, overlay);
            overlay = null;
        }
    }

    void hideOverlay() {
        if (overlay == null) return;
        destroyWeb(overlayWm, overlay, overlay);
        overlay = null;
    }

    /** Remove the window first, the WebView has to be detached before it's destroyed. */
    static void destroyWeb(WindowManager wm, View windowRoot, WebView web) {
        if (wm != null && windowRoot != null && windowRoot.isAttachedToWindow()) {
            try { wm.removeViewImmediate(windowRoot); } catch (Exception ignored) { }
        }
        if (web == null) return;
        if (web.getParent() instanceof android.view.ViewGroup) ((android.view.ViewGroup) web.getParent()).removeView(web);
        try { web.destroy(); } catch (Exception ignored) { }
    }

    // single mode

    int dp(float v) { return Math.round(v * mainCtx.getResources().getDisplayMetrics().density); }

    Point mainSize() {
        Display d = ((DisplayManager) getSystemService(Context.DISPLAY_SERVICE)).getDisplay(Display.DEFAULT_DISPLAY);
        return realSize(d);
    }

    int panelWidthPx() {
        Point s = mainSize();
        return s.x * CompanionWeb.panelWidth(this) / 100;
    }

    void showSingle() {
        if (bubble != null) return;
        try {
            MainActivity.closeIfOpen();
            Display d = ((DisplayManager) getSystemService(Context.DISPLAY_SERVICE)).getDisplay(Display.DEFAULT_DISPLAY);
            mainCtx = createDisplayContext(d);
            mainWm = (WindowManager) mainCtx.getSystemService(Context.WINDOW_SERVICE);
            int size = dp(BUBBLE_DP);
            bubbleLp = new WindowManager.LayoutParams(size, size,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                            | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                            | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                    PixelFormat.TRANSLUCENT);
            bubbleLp.gravity = Gravity.TOP | Gravity.RIGHT;
            bubbleLp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
            bubbleLp.x = bubbleX(false);
            bubbleLp.y = clampBubbleY(CompanionWeb.prefs(this).getInt("bubbleY", mainSize().y / 3));
            bubbleLp.setTitle("Essentials Companion button");
            bubble = new BallView(mainCtx);
            mainWm.addView(bubble, bubbleLp);
        } catch (Exception e) {
            hideSingle();
        }
    }

    void hideSingle() {
        if (panel != null) panel.animate().cancel();
        if (panelWeb != null) panelWeb.animate().cancel();
        if (panelWeb != null || panel != null) destroyWeb(mainWm, panel, panelWeb);
        panel = null; panelWeb = null; panelLp = null; panelOpen = false;
        if (bubble != null && bubble.isAttachedToWindow()) {
            try { mainWm.removeViewImmediate(bubble); } catch (Exception ignored) { }
        }
        bubble = null;
    }

    int bubbleX(boolean open) {
        if (!open) return 0;
        int pw = panelWidthPx();
        // full width: the button stays on the right, on top of the panel
        return pw >= mainSize().x - dp(BUBBLE_DP) ? 0 : pw;
    }

    int clampBubbleY(int y) {
        int max = mainSize().y - dp(BUBBLE_DP);
        return Math.max(0, Math.min(max, y));
    }

    void toggleOpen() { setPanelOpen(!panelOpen); }

    void setPanelOpen(boolean open) {
        if (bubble == null || open == panelOpen) return;
        panelOpen = open;
        if (open) openPanel(); else closePanelAnimated();
    }

    void openPanel() {
        try {
            int w = panelWidthPx();
            if (panelWeb == null) {
                java.io.File running = CompanionWeb.runningGame(ALIVE_FRESH_MS, Long.MAX_VALUE);
                if (running != null) CompanionWeb.useGame(this, running);
                panelWeb = CompanionWeb.create(mainCtx, this::setOverlayFocusable);
                watchFocus(panelWeb);
                panel = new FrameLayout(mainCtx);
                panel.addView(panelWeb, new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
                panelLp = new WindowManager.LayoutParams(w, mainSize().y,
                        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                                | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN
                                | WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS
                                | WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                                | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                        PixelFormat.TRANSLUCENT);   // the part not yet slid in shows the game
                panelLp.gravity = Gravity.TOP | Gravity.RIGHT;
                panelLp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS;
                panelLp.setTitle("Essentials Companion panel");
            } else {
                panelWeb.onResume();
            }
            panelWeb.animate().cancel();
            panelLp.width = w;
            panelLp.height = mainSize().y;
            panelLp.flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
            if (!panel.isAttachedToWindow()) mainWm.addView(panel, panelLp);
            else mainWm.updateViewLayout(panel, panelLp);
            panelWeb.setTranslationX(w);
            panelWeb.animate().translationX(0).setDuration(220).start();
            // the button has to stay above the panel, and newer windows go on top
            bubbleLp.x = bubbleX(true);
            try { mainWm.removeViewImmediate(bubble); } catch (Exception ignored) { }
            mainWm.addView(bubble, bubbleLp);
            bubble.invalidate();
        } catch (Exception e) {
            panelOpen = false;
        }
    }

    void closePanelAnimated() {
        if (panel == null || panelWeb == null) return;
        dropFocus();
        bubbleLp.x = bubbleX(false);
        try { mainWm.updateViewLayout(bubble, bubbleLp); } catch (Exception ignored) { }
        bubble.invalidate();
        panelWeb.animate().cancel();
        panelWeb.animate().translationX(panelLp.width).setDuration(200).withEndAction(() -> {
            if (panelOpen || panel == null) return;
            if (panel.isAttachedToWindow()) {
                try { mainWm.removeViewImmediate(panel); } catch (Exception ignored) { }
            }
            panelWeb.onPause();
        }).start();
    }

    /** Puts the panel and button back in place after a change of width or a rotation. */
    void layoutSingle() {
        if (bubble == null) return;
        bubbleLp.x = bubbleX(panelOpen);
        bubbleLp.y = clampBubbleY(bubbleLp.y);
        try { mainWm.updateViewLayout(bubble, bubbleLp); } catch (Exception ignored) { }
        if (panelOpen && panel != null && panel.isAttachedToWindow()) {
            panelLp.width = panelWidthPx();
            panelLp.height = mainSize().y;
            try { mainWm.updateViewLayout(panel, panelLp); } catch (Exception ignored) { }
        }
    }

    // holding SELECT

    /** Only in single mode with the button on screen. The game still gets every key. */
    void updateKeyFilter() {
        boolean want = bubble != null && CompanionWeb.prefs(this).getBoolean("selectToggle", true);
        if (want == keyFilterOn) return;
        try {
            AccessibilityServiceInfo info = getServiceInfo();
            if (info == null) return;
            if (want) info.flags |= AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
            else info.flags &= ~AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS;
            setServiceInfo(info);
            keyFilterOn = want;
        } catch (Exception ignored) { }
        if (!want) handler.removeCallbacks(selectHeld);
    }

    final Runnable selectHeld = () -> { if (bubble != null) toggleOpen(); };

    @Override
    protected boolean onKeyEvent(KeyEvent e) {
        if (keyFilterOn && e.getKeyCode() == KeyEvent.KEYCODE_BUTTON_SELECT) {
            if (e.getAction() == KeyEvent.ACTION_DOWN && e.getRepeatCount() == 0) {
                handler.removeCallbacks(selectHeld);
                handler.postDelayed(selectHeld, SELECT_HOLD_MS);
            } else if (e.getAction() == KeyEvent.ACTION_UP) {
                handler.removeCallbacks(selectHeld);
            }
        }
        return false;   // never eat input: the game gets every key
    }

    // typing in text fields

    /** Take the focus and keyboard only while typing. */
    void setOverlayFocusable(boolean focusable) {
        handler.post(() -> {
            View win; WebView web; WindowManager wm; WindowManager.LayoutParams lp;
            if (overlay != null) { win = overlay; web = overlay; wm = overlayWm; lp = overlayLp; }
            else if (panelOpen && panel != null && panel.isAttachedToWindow()) { win = panel; web = panelWeb; wm = mainWm; lp = panelLp; }
            else return;
            InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
            try {
                if (focusable) {
                    lp.flags &= ~WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
                    wm.updateViewLayout(win, lp);
                    web.requestFocus();
                    web.postDelayed(() -> { if (imm != null && web.isAttachedToWindow()) imm.showSoftInput(web, 0); }, 150);
                } else {
                    if (imm != null) imm.hideSoftInputFromWindow(web.getWindowToken(), 0);
                    lp.flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
                    wm.updateViewLayout(win, lp);
                }
            } catch (Exception ignored) { }
        });
    }

    /**
     * The page gives the focus back on "focusout", but that never comes when you close the
     * keyboard with Back or when the field gets re-rendered. The overlay then kept the focus
     * and the controller did nothing in the game. So also give it back when the keyboard
     * hides or the window loses focus.
     */
    boolean imeShown = false;
    void watchFocus(WebView web) {
        web.setOnApplyWindowInsetsListener((v, insets) -> {
            boolean ime = insets.isVisible(android.view.WindowInsets.Type.ime());
            if (imeShown && !ime) releaseFocus(web);
            imeShown = ime;
            return v.onApplyWindowInsets(insets);
        });
        web.getViewTreeObserver().addOnWindowFocusChangeListener(has -> { if (!has) releaseFocus(web); });
    }

    void releaseFocus(WebView web) {
        setOverlayFocusable(false);
        resetPageFocus(web);
    }

    static void resetPageFocus(WebView web) {
        if (web == null) return;
        try {
            web.evaluateJavascript("try{document.activeElement&&document.activeElement.blur();focusWanted=false;}catch(e){}", null);
        } catch (Exception ignored) { }
    }

    /** Closed while typing: the game gets the focus back. */
    void dropFocus() {
        if (panelLp == null || panel == null || (panelLp.flags & WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) != 0) return;
        InputMethodManager imm = (InputMethodManager) getSystemService(Context.INPUT_METHOD_SERVICE);
        if (imm != null && panelWeb != null) imm.hideSoftInputFromWindow(panelWeb.getWindowToken(), 0);
        panelLp.flags |= WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE;
        try { mainWm.updateViewLayout(panel, panelLp); } catch (Exception ignored) { }
        resetPageFocus(panelWeb);
    }

    @Override
    public void onInterrupt() { }

    @Override
    public void onDestroy() {
        hideCompanion();
        if (instance == this) instance = null;
        super.onDestroy();
    }

    // the button

    /** See-through Poké Ball. Tap to open or close, drag to move it up and down. */
    final class BallView extends View {
        final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        final int slop;
        float downRawY; int downY; boolean dragging;

        BallView(Context c) {
            super(c);
            slop = ViewConfiguration.get(c).getScaledTouchSlop();
            setAlpha(0.8f);
            setContentDescription("Essentials Companion");
        }

        @Override protected void onDraw(Canvas c) {
            float w = getWidth(), h = getHeight();
            float r = Math.min(w, h) / 2f - dp(2);
            float cx = w / 2f, cy = h / 2f;
            float stroke = Math.max(2f, r * 0.12f);
            RectF oval = new RectF(cx - r, cy - r, cx + r, cy + r);
            p.setStyle(Paint.Style.FILL);
            p.setColor(panelOpen ? 0xFF6B5BD6 : 0xFFE3350D);        // purple-ish while open: "tap to close"
            c.drawArc(oval, 180, 180, true, p);
            p.setColor(0xFFF4F4F4);
            c.drawArc(oval, 0, 180, true, p);
            p.setColor(0xFF222222);
            c.drawRect(cx - r, cy - stroke / 2f, cx + r, cy + stroke / 2f, p);
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeWidth(stroke);
            c.drawCircle(cx, cy, r - stroke / 2f, p);
            p.setStyle(Paint.Style.FILL);
            c.drawCircle(cx, cy, r * 0.32f, p);
            p.setColor(0xFFF4F4F4);
            c.drawCircle(cx, cy, r * 0.32f - stroke, p);
        }

        @Override public boolean onTouchEvent(MotionEvent e) {
            switch (e.getActionMasked()) {
                case MotionEvent.ACTION_DOWN:
                    downRawY = e.getRawY(); downY = bubbleLp.y; dragging = false;
                    return true;
                case MotionEvent.ACTION_MOVE:
                    float dy = e.getRawY() - downRawY;
                    if (!dragging && Math.abs(dy) > slop) dragging = true;
                    if (dragging) {
                        bubbleLp.y = clampBubbleY(downY + Math.round(dy));
                        try { mainWm.updateViewLayout(this, bubbleLp); } catch (Exception ignored) { }
                    }
                    return true;
                case MotionEvent.ACTION_UP:
                    if (dragging) CompanionWeb.prefs(getContext()).edit().putInt("bubbleY", bubbleLp.y).apply();
                    else { performClick(); post(GameWatcherService.this::toggleOpen); }   // not while our window dispatches the touch
                    return true;
                case MotionEvent.ACTION_CANCEL:
                    return true;
            }
            return false;
        }

        @Override public boolean performClick() { return super.performClick(); }
    }
}
