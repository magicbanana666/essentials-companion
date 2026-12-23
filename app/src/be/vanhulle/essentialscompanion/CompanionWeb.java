package be.vanhulle.essentialscompanion;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Environment;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;

/**
 * The page itself: a WebView with the app (https://app.local/app/...) and the game folder
 * (https://app.local/game/...). Used by MainActivity and by the overlay.
 */
public final class CompanionWeb {
    public static final String HOST = "app.local";
    public static final String JOIPLAY_ROOT = "/storage/emulated/0/JoiPlay";
    /** Only used until a game with the plugin has run once. */
    public static final String DEFAULT_GAME_DIR = JOIPLAY_ROOT + "/Pokemon Fire Ash 3.7";

    /** The page asks for the keyboard with this. */
    public interface Host { void setFocusable(boolean focusable); }

    private CompanionWeb() { }

    public static String gameDir(Context ctx) {
        return prefs(ctx).getString("gameDir", DEFAULT_GAME_DIR);
    }

    /** Games in the JoiPlay folder that have a DualScreen folder. */
    static File[] companionGames() {
        File[] kids = new File(JOIPLAY_ROOT).listFiles();
        if (kids == null) return new File[0];
        java.util.List<File> out = new java.util.ArrayList<>();
        for (File k : kids) if (k.isDirectory() && new File(k, "DualScreen").isDirectory()) out.add(k);
        return out.toArray(new File[0]);
    }

    /** Last sign of life of this game (alive.txt or boot.txt), 0 if there was none. */
    static long lastSeen(File game) {
        File ds = new File(game, "DualScreen");
        return Math.max(new File(ds, "alive.txt").lastModified(), new File(ds, "boot.txt").lastModified());
    }

    /**
     * The game that's running now: a heartbeat newer than freshMs or started after notBefore.
     * The newest wins, null if there is none.
     */
    static File runningGame(long freshMs, long notBefore) {
        long now = System.currentTimeMillis();
        File best = null; long bestT = 0;
        for (File g : companionGames()) {
            File ds = new File(g, "DualScreen");
            long alive = new File(ds, "alive.txt").lastModified();
            long boot = new File(ds, "boot.txt").lastModified();
            long t = 0;
            if (alive > 0 && now - alive < freshMs) t = alive;
            if (boot > 0 && boot >= notBefore) t = Math.max(t, boot);
            if (t > bestT) { bestT = t; best = g; }
        }
        return best;
    }

    /** The game you played last, for when no game is running. */
    static File lastPlayedGame() {
        File best = null; long bestT = 0;
        for (File g : companionGames()) { long t = lastSeen(g); if (t > bestT) { bestT = t; best = g; } }
        return best;
    }

    /** Switch to this game, unless a folder was picked in the settings. */
    static void useGame(Context ctx, File game) {
        if (game == null || prefs(ctx).getBoolean("gameDirPinned", false)) return;
        prefs(ctx).edit().putString("gameDir", game.getAbsolutePath()).apply();
    }

    static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences("cfg", Context.MODE_PRIVATE);
    }

    /** The bottom screen, or null if there's only one. */
    static android.view.Display secondDisplay(Context ctx) {
        android.hardware.display.DisplayManager dm =
                (android.hardware.display.DisplayManager) ctx.getSystemService(Context.DISPLAY_SERVICE);
        for (android.view.Display d : dm.getDisplays()) {
            if (d.getDisplayId() != android.view.Display.DEFAULT_DISPLAY
                    && (d.getFlags() & android.view.Display.FLAG_PRESENTATION) != 0) return d;
        }
        return null;
    }

    static final String MODE_DUAL = "dual", MODE_SINGLE = "single";

    /** The chosen mode. Nothing chosen: "dual" with two screens, else "single". */
    static String screenMode(Context ctx) {
        String m = prefs(ctx).getString("screenMode", null);
        if (MODE_DUAL.equals(m) || MODE_SINGLE.equals(m)) return m;
        return secondDisplay(ctx) != null ? MODE_DUAL : MODE_SINGLE;
    }

    /** The mode we really use, "dual" needs a second screen. */
    static boolean singleScreen(Context ctx) {
        return MODE_SINGLE.equals(screenMode(ctx)) || secondDisplay(ctx) == null;
    }

    /** Panel width in % of the screen (single mode). */
    static int panelWidth(Context ctx) {
        return clampPanelWidth(prefs(ctx).getInt("panelWidth", 45));
    }

    static int clampPanelWidth(int p) { return Math.max(25, Math.min(100, p)); }

    /** Saves the mode and moves the companion right away. */
    static void setScreenMode(Context ctx, String mode) {
        if (!MODE_DUAL.equals(mode) && !MODE_SINGLE.equals(mode)) return;
        if (mode.equals(prefs(ctx).getString("screenMode", null))) return;
        prefs(ctx).edit().putString("screenMode", mode).apply();
        GameWatcherService.settingsChanged(true);
    }

    static void setPanelWidth(Context ctx, int percent) {
        prefs(ctx).edit().putInt("panelWidth", clampPanelWidth(percent)).apply();
        GameWatcherService.settingsChanged(false);
    }

    public static WebView create(Context ctx, Host host) {
        WebView web = new WebView(ctx);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setUseWideViewPort(true);   // the page sets its own width (steadySize in index.html)
        s.setCacheMode(WebSettings.LOAD_NO_CACHE);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        web.setBackgroundColor(0xFF15131F);
        web.addJavascriptInterface(new Bridge(ctx, host), "Native");
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest req) {
                Uri u = req.getUrl();
                if (!HOST.equals(u.getHost())) return null;
                return serve(ctx, u.getPath());
            }
        });
        web.loadUrl("https://" + HOST + "/app/index.html");
        return web;
    }

    static final Map<String, String> MIME = new HashMap<>();
    static {
        MIME.put("html", "text/html");
        MIME.put("js", "application/javascript");
        MIME.put("css", "text/css");
        MIME.put("json", "application/json");
        MIME.put("png", "image/png");
        MIME.put("svg", "image/svg+xml");
        MIME.put("txt", "text/plain");
        MIME.put("woff2", "font/woff2");
        MIME.put("ttf", "font/ttf");
    }

    static String mimeOf(String name) {
        int dot = name.lastIndexOf('.');
        String ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : "";
        String m = MIME.get(ext);
        return m != null ? m : "application/octet-stream";
    }

    static WebResourceResponse serve(Context ctx, String path) {
        try {
            if (path == null) return notFound();
            if (path.startsWith("/app/")) {
                String rel = path.substring(5);
                InputStream in = ctx.getAssets().open("www/" + rel);
                return ok(mimeOf(rel), in);
            }
            if (path.startsWith("/game/")) {
                String rel = path.substring(6);
                if (rel.contains("..")) return notFound();
                String dir = gameDir(ctx);
                File f = new File(dir, rel);
                if (!f.isFile()) {
                    for (String ext : new String[]{".png", ".PNG"}) {
                        File g = new File(dir, rel + ext);
                        if (g.isFile()) { f = g; break; }
                    }
                }
                if (!f.isFile()) return notFound();
                return ok(mimeOf(f.getName()), new FileInputStream(f));
            }
        } catch (Exception e) {
            return notFound();
        }
        return notFound();
    }

    static WebResourceResponse ok(String mime, InputStream in) {
        WebResourceResponse r = new WebResourceResponse(mime, "utf-8", in);
        Map<String, String> h = new HashMap<>();
        h.put("Cache-Control", mime.startsWith("image/") ? "max-age=3600" : "no-store");
        h.put("Access-Control-Allow-Origin", "*");
        r.setResponseHeaders(h);
        return r;
    }

    static WebResourceResponse notFound() {
        WebResourceResponse r = new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
        r.setStatusCodeAndReasonPhrase(404, "Not Found");
        return r;
    }

    static final class Bridge {
        final Context ctx;
        final Host host;

        Bridge(Context ctx, Host host) { this.ctx = ctx; this.host = host; }

        @JavascriptInterface
        public String getGameDir() { return gameDir(ctx); }

        /** Last change of a game file in ms, 0 if it's missing. Lets the page skip files that didn't change. */
        @JavascriptInterface
        public long mtime(String rel) {
            if (rel == null || rel.contains("..")) return 0;
            return new File(gameDir(ctx), rel).lastModified();
        }

        @JavascriptInterface
        public String getAppVersion() {
            try { return ctx.getPackageManager().getPackageInfo(ctx.getPackageName(), 0).versionName; }
            catch (Exception e) { return "?"; }
        }

        @JavascriptInterface
        public void setGameDir(String dir) { prefs(ctx).edit().putString("gameDir", dir).putBoolean("gameDirPinned", true).apply(); }

        /** Follow whichever game is running again. */
        @JavascriptInterface
        public void setGameDirAuto() {
            prefs(ctx).edit().putBoolean("gameDirPinned", false).apply();
            File g = runningGame(4_000, Long.MAX_VALUE);
            useGame(ctx, g != null ? g : lastPlayedGame());
        }

        @JavascriptInterface
        public boolean isGameDirPinned() { return prefs(ctx).getBoolean("gameDirPinned", false); }

        @JavascriptInterface
        public boolean hasStorageAccess() { return Environment.isExternalStorageManager(); }

        @JavascriptInterface
        public void setFocusable(boolean focusable) { if (host != null) host.setFocusable(focusable); }

        /** "dual" = on the second screen, "single" = button and panel on the game screen. */
        @JavascriptInterface
        public String getScreenMode() { return screenMode(ctx); }

        /** Saves the mode and moves the companion right away. */
        @JavascriptInterface
        public void setScreenMode(String mode) { CompanionWeb.setScreenMode(ctx, mode); }

        @JavascriptInterface
        public boolean hasSecondDisplay() { return secondDisplay(ctx) != null; }

        /** Panel width in % (25-100). */
        @JavascriptInterface
        public int getPanelWidth() { return panelWidth(ctx); }

        @JavascriptInterface
        public void setPanelWidth(int percent) { CompanionWeb.setPanelWidth(ctx, percent); }

        /** Holding SELECT opens and closes the panel. */
        @JavascriptInterface
        public boolean getSelectToggle() { return prefs(ctx).getBoolean("selectToggle", true); }

        @JavascriptInterface
        public void setSelectToggle(boolean on) {
            prefs(ctx).edit().putBoolean("selectToggle", on).apply();
            GameWatcherService.settingsChanged(false);
        }

        /** Closes the panel, for a button in the page. */
        @JavascriptInterface
        public void hidePanel() { GameWatcherService.closePanel(); }

        /** Send commands to the game. If cmd.json is still waiting there, add them to it. */
        @JavascriptInterface
        public boolean sendCommands(String jsonArray) {
            synchronized (CompanionWeb.class) {
                try {
                    File dir = new File(gameDir(ctx), "DualScreen");
                    dir.mkdirs();
                    File f = new File(dir, "cmd.json");
                    String body = jsonArray == null ? "" : jsonArray.trim();
                    if (!body.startsWith("[") || body.length() <= 2) return true;   // nothing to queue: keep what is pending
                    if (f.isFile()) {
                        String old = new String(java.nio.file.Files.readAllBytes(f.toPath()), "UTF-8").trim();
                        if (old.startsWith("[") && old.endsWith("]") && old.length() > 2 && body.startsWith("[") && body.length() > 2) {
                            body = old.substring(0, old.length() - 1) + "," + body.substring(1);
                        }
                    }
                    File tmp = new File(dir, "cmd.json.part");
                    java.nio.file.Files.write(tmp.toPath(), body.getBytes("UTF-8"));
                    if (!tmp.renameTo(f)) {
                        java.nio.file.Files.write(f.toPath(), body.getBytes("UTF-8"));
                        tmp.delete();
                    }
                    return true;
                } catch (Exception e) {
                    return false;
                }
            }
        }

        @JavascriptInterface
        public String listJoiPlayGames() {
            File root = new File("/storage/emulated/0/JoiPlay");
            StringBuilder sb = new StringBuilder();
            File[] kids = root.listFiles();
            if (kids != null) for (File k : kids) {
                if (k.isDirectory() && new File(k, "Game.ini").isFile()) {
                    if (sb.length() > 0) sb.append('\n');
                    sb.append(k.getAbsolutePath());
                }
            }
            return sb.toString();
        }
    }
}
