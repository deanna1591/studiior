package app.studiior.reformcollective;

import android.content.Intent;
import android.net.Uri;
import android.webkit.CookieManager;
import android.webkit.WebView;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {

    // Decision 127: an App Link for this studio's member host (an email link,
    // the payment return) opens in the app. The rule matches
    // native/lib/shell.mjs resolveDeepLink: https, exactly the member host.
    // While the bundled launcher is still showing, it picks the link up itself
    // (App.getLaunchUrl / appUrlOpen), so this only acts once the member app or
    // the offline page is on screen.
    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        if (bridge == null || intent == null || !Intent.ACTION_VIEW.equals(intent.getAction())) return;
        Uri url = intent.getData();
        if (url == null) return;
        String host = bridge.getConfig().getPluginConfiguration("StudiiorShell").getString("memberHost", "");
        if (!"https".equals(url.getScheme()) || host.isEmpty()) return;
        if (url.getHost() == null || !url.getHost().equalsIgnoreCase(host)) return;
        if (url.getUserInfo() != null) return;
        if (url.getPort() != -1 && url.getPort() != 443) return;
        WebView webView = bridge.getWebView();
        if (webView == null) return;
        String current = webView.getUrl();
        String local = bridge.getLocalUrl();
        if (current == null) return;
        if (local != null && current.startsWith(local)) {
            String path = Uri.parse(current).getPath();
            if (path == null || path.equals("/") || path.equals("/index.html")) return;
        }
        webView.loadUrl(url.toString());
    }

    // Keep the sign-in cookie across launches: write cookies to disk whenever
    // the app leaves the foreground.
    @Override
    public void onPause() {
        super.onPause();
        CookieManager.getInstance().flush();
    }
}
