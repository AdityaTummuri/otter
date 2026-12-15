# The WebView calls these from JavaScript; keep them through R8.
-keepclassmembers class io.github.adityatummuri.otter.TerminalBridge {
    @android.webkit.JavascriptInterface <methods>;
}
