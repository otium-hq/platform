package run.otium.e2e.plugin;

import android.app.Activity;
import android.os.Bundle;
import android.webkit.WebView;
import android.webkit.WebViewClient;

/** The test plug-in's phone app: its web page, and nothing else. The intent's data says where; the emulator's host by default. */
public class MainActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        WebView web = new WebView(this);
        web.getSettings().setJavaScriptEnabled(true);
        // Reason: without a client, links and forms open in the browser
        web.setWebViewClient(new WebViewClient());
        setContentView(web);
        String url = getIntent().getDataString();
        web.loadUrl(url != null ? url : "http://10.0.2.2:8020/");
    }
}
