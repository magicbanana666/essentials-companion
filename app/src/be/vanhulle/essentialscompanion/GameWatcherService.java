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
 * Shows the companion while a supported game is in front, and hides it when you leave
 * the game (quit, home button, other app). Coming back shows it again.
 *
 * Two screen modes (see CompanionWeb.screenMode):
 *  - dual:   the companion fills the second (bottom) screen.
 *  - single: a small floating Poké Ball button sits on the game screen; tapping it
 *            slides the companion in from the right, tapping it again slides it away.
 *            Holding SELECT on the controller does the same (optional).
 *
 * Everything is shown as accessibility overlay windows instead of an activity: an
 * activity would take the input focus, so the controller would stop working in the
 * game. Overlays never take the focus (except while typing in a text field), so the
 * game keeps all controller input.
 *
 * The running game is recognised by DualScreen/alive.txt, which the in-game plugin
 * refreshes every second; the companion switches to that game's folder by itself.
 * Only package/class names of window changes are used; no screen content is read.
 */
public class GameWatcherService extends AccessibilityService {
    static final String RUNTIME_PKG = "cyou.joiplay.runtime.rpgmaker";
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

    // dual mode: full-screen overlay on the second screen
    WebView overlay;
    WindowManager overlayWm;
    WindowManager.LayoutParams overlayLp;

    // single mode: floating button + slide-in panel on the game screen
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
     * After the device sleeps and wakes, the overlay could get the main screen's
     * size (1920 wide) instead of the second screen's, so the page was laid out too
     * wide and looked zoomed in / cut off. The overlay therefore gets the second
     * screen's exact size, re-checked on every display change (screen on/off,
     * rotation); if the view still has the wrong size it is rebuilt.
     * In single mode a display change re-sizes the panel and keeps the button on screen.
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

    /** True while the companion covers the second screen (dual mode). */
    static boolean overlayShown() {
        GameWatcherService s = instance;
        return s != null && s.overlay != null;
    }

    /** Called from the page's settings (any thread). modeChanged: re-place the companion. */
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
        // After an app update (or a service restart) no window event comes while the game
        // keeps running: if a game is alive right now, show the companion again.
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

        if (RUNTIME_PKG.equals(pkg)) {
            if (!gameOnTop) { gameOnTop = true; gameOnTopSince = System.currentTimeMillis(); }
            handler.removeCallbacks(hideCheck);
            startPolling();
        } else {
            gameOnTop = false;
            handler.removeCallbacks(hideCheck);
            handler.postDelayed(hideCheck, HIDE_DELAY_MS);
        }
    }

    /** Overlays, keyboards, system UI and our own windows never count as "something else on top". */
    boolean ignored(String pkg, CharSequence cls) {
        if (pkg.equals(getPackageName())) {
            // In single mode our own activity opens on the game screen: then the game is not in front.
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

    /** The app draws on the main screen's rhythm (120 Hz on the Thor). When the second
     *  screen runs at 60 Hz, frames land unevenly there and scrolling judders although
     *  no frame is late. Ask that screen for its fastest mode (same size) while shown. */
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

    // ------------------------------------------------------------------ dual mode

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

    /** Removes the window synchronously first, so the WebView is detached when it is destroyed. */
    static void destroyWeb(WindowManager wm, View windowRoot, WebView web) {
        if (wm != null && windowRoot != null && windowRoot.isAttachedToWindow()) {
            try { wm.removeViewImmediate(windowRoot); } catch (Exception ignored) { }
        }
        if (web == null) return;
        if (web.getParent() instanceof android.view.ViewGroup) ((android.view.ViewGroup) web.getParent()).removeView(web);
        try { web.destroy(); } catch (Exception ignored) { }
    }

    // ------------------------------------------------------------------ single mode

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
        // a full-width panel: the button stays at the right edge, on top of the panel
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
            // keep the button above the panel (later windows of the same type are on top)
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

    /** Re-applies panel width and button position (width setting, rotation). */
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

    // ------------------------------------------------------------------ controller: hold SELECT

    /** Only in single mode while the button is shown; key events are never consumed. */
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

    // ------------------------------------------------------------------ focus for text fields

    /** Text fields in the page: take focus (and the keyboard) only while typing. */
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

    /** The page asks for focus only while a text field is used, and gives it back on
     *  "focusout". That event does not come when the keyboard is closed with Back (the
     *  field stays focused) or when the field is re-rendered away: then the overlay kept
     *  the focus and the controller no longer reached the game. So also give the focus
     *  back here whenever the keyboard hides or the window loses focus. */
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

    /** Closing the panel while typing: give the focus back to the game. */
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

    // ------------------------------------------------------------------ the floating button

    /** Semi-transparent Poké Ball: tap toggles the panel, drag moves it up/down along the edge. */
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
