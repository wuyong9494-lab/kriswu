package test.local.hours;
import android.app.Activity;
import android.os.Bundle;
import android.webkit.*;
import android.net.Uri;
import java.io.ByteArrayInputStream;

// Temporary, unsigned-source fixture compiled on the runner. Loads loopback only.
public final class Hours extends Activity {
  private WebView view;
  private static boolean local(Uri u) {
    return "http".equals(u.getScheme()) && "127.0.0.1".equals(u.getHost()) && u.getPort() == 18385;
  }
  @Override public void onCreate(Bundle state) {
    setTheme(getIntent().getBooleanExtra("dark",false) ? android.R.style.Theme_DeviceDefault_NoActionBar : android.R.style.Theme_DeviceDefault_Light_NoActionBar);
    super.onCreate(state);
    getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_FULLSCREEN);
    WebView.setWebContentsDebuggingEnabled(true);
    view = new WebView(this);
    view.getSettings().setJavaScriptEnabled(true);
    view.getSettings().setDomStorageEnabled(true);
    view.getSettings().setAllowFileAccess(false);
    view.getSettings().setAllowContentAccess(false);
    view.getSettings().setUseWideViewPort(true);
    view.setWebViewClient(new WebViewClient() {
      // Map CSS coordinates to adb input pixels on displays with a cutout.
      @Override public void onPageFinished(WebView w, String url) {
        int[] pos = new int[2];
        w.getLocationOnScreen(pos);
        w.evaluateJavascript("window.fixtureOrigin=[" + pos[0] + "," + pos[1] + "]", null);
      }
      @Override public boolean shouldOverrideUrlLoading(WebView w, WebResourceRequest req) {
        return !local(req.getUrl());
      }
      @Override public WebResourceResponse shouldInterceptRequest(WebView w, WebResourceRequest req) {
        if (local(req.getUrl())) return null;
        return new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
      }
    });
    setContentView(view);
    view.loadUrl("http://127.0.0.1:18385/start");
  }
  @Override public void onBackPressed() {
    if (view.canGoBack()) view.goBack();
    else super.onBackPressed();
  }
}
