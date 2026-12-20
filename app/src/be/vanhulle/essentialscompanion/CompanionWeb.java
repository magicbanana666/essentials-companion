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
 * The companion UI: a WebView that serves the bundled page (https://app.local/app/...)
 * and the game folder (https://app.local/game/...). Used both by MainActivity and by
 * the overlay window that GameWatcherService shows on the second screen.
 */
public final class CompanionWeb {
    public static final String HOST = "app.local";
    public static final String JOIPLAY_ROOT = "/storage/emulated/0/JoiPlay";
    /** Used only until a game with the companion plugin has run once. */
    public static final String DEFAULT_GAME_DIR = JOIPLAY_ROOT + "/Pokemon Fire Ash 3.7";

    /** Lets the page ask for keyboard focus while you type in a text field. */
    public interface Host { void setFocusable(boolean focusable); }

    private CompanionWeb() { }

    public static String gameDir(Context ctx) {
        return prefs(ctx).getString("gameDir", DEFAULT_GAME_DIR);
    }

    /** JoiPlay game folders that contain the companion plugin's DualScreen folder. */
    static File[] companionGames() {
        File[] kids = new File(JOIPLAY_ROOT).listFiles();
        if (kids == null) return new File[0];
        java.util.List<File> out = new java.util.ArrayList<>();
        for (File k : kids) if (k.isDirectory() && new File(k, "DualScreen").isDirectory()) out.add(k);
        return out.toArray(new File[0]);
    }

    /** Time the plugin of this game last showed a sign of life (alive.txt / boot.txt), 0 if never. */
    static long lastSeen(File game) {
        File ds = new File(game, "DualScreen");
        return Math.max(new File(ds, "alive.txt").lastModified(), new File(ds, "boot.txt").lastModified());
    }

    /**
     * The game whose plugin is running now (heartbeat newer than freshMs, or booted
     * after notBefore), else null. With several candidates the newest wins.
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

    /** The most recently played companion game (for opening the app outside the game). */
    static File lastPlayedGame() {
        File best = null; long bestT = 0;
        for (File g : companionGames()) { long t = lastSeen(g); if (t > bestT) { bestT = t; best = g; } }
        return best;
    }

    /** Switches the companion to this game unless the user pinned a folder in the settings. */
    static void useGame(Context ctx, File game) {
        if (game == null || prefs(ctx).getBoolean("gameDirPinned", false)) return;
        prefs(ctx).edit().putString("gameDir", game.getAbsolutePath()).apply();
    }

    static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences("cfg", Context.MODE_PRIVATE);
    }

    /** The second (bottom) screen, or null on a one-screen device. */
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

    /** The chosen screen mode; without a choice "dual" when a second screen exists, else "single". */
    static String screenMode(Context ctx) {
        String m = prefs(ctx).getString("screenMode", null);
        if (MODE_DUAL.equals(m) || MODE_SINGLE.equals(m)) return m;
        return secondDisplay(ctx) != null ? MODE_DUAL : MODE_SINGLE;
    }

    /** What is actually used: "dual" falls back to single when the second screen is missing. */
    static boolean singleScreen(Context ctx) {
        return MODE_SINGLE.equals(screenMode(ctx)) || secondDisplay(ctx) == null;
    }

    /** Width of the slide-in panel in single-screen mode, in percent of the screen width. */
    static int panelWidth(Context ctx) {
        return clampPanelWidth(prefs(ctx).getInt("panelWidth", 45));
    }

    static int clampPanelWidth(int p) { return Math.max(25, Math.min(100, p)); }

    /** Saves the screen mode ("dual"/"single") and re-places a shown companion right away. */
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

        /** Last-modified time (ms) of a file in the game folder, 0 if missing: lets the page skip unchanged files. */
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

        /** Back to automatic: follow whichever supported game is running. */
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

        /** "dual" (companion on the second screen) or "single" (floating button + slide-in panel on the game screen). */
        @JavascriptInterface
        public String getScreenMode() { return screenMode(ctx); }

        /** Saves the mode and re-places the companion right away. */
        @JavascriptInterface
        public void setScreenMode(String mode) { CompanionWeb.setScreenMode(ctx, mode); }

        @JavascriptInterface
        public boolean hasSecondDisplay() { return secondDisplay(ctx) != null; }

        /** Single-screen panel width in percent of the screen width (25-100). */
        @JavascriptInterface
        public int getPanelWidth() { return panelWidth(ctx); }

        @JavascriptInterface
        public void setPanelWidth(int percent) { CompanionWeb.setPanelWidth(ctx, percent); }

        /** Single-screen mode: holding SELECT on the controller toggles the panel. */
        @JavascriptInterface
        public boolean getSelectToggle() { return prefs(ctx).getBoolean("selectToggle", true); }

        @JavascriptInterface
        public void setSelectToggle(boolean on) {
            prefs(ctx).edit().putBoolean("selectToggle", on).apply();
            GameWatcherService.settingsChanged(false);
        }

        /** Single-screen mode: slide the panel away (e.g. from a close button in the page). */
        @JavascriptInterface
        public void hidePanel() { GameWatcherService.closePanel(); }

        /** Queue commands for the game: merges with a pending cmd.json that was not picked up yet. */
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
