package kr.livbus.app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.view.ViewGroup
import android.webkit.*
import android.widget.FrameLayout
import android.widget.Toast
import org.json.JSONObject

object Browser {
    const val HOST = "chltmddbsbus.vercel.app"
    var view: WebView? = null
    var bridge = ""
    var tracking = false
    var gps = false
    var audioMode = "bluetooth"
    var voice = "yuna"
    var sound = true
    fun js(script: String) { view?.post { view?.evaluateJavascript(script, null) } }
    fun handle(context: Context, data: JSONObject) {
        when {
            data.has("audioOutput") -> audioMode = data.optString("audioOutput")
            data.has("voicePick") -> voice = data.optString("voicePick")
            data.has("voicePreview") -> TripService.speak("천호역까지 한 개 역 남았습니다. 하차 준비를 하세요.", true)
            data.has("trackingActive") -> {
                tracking = data.optBoolean("trackingActive")
                if (tracking) {
                    if (context.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
                        android.widget.Toast.makeText(context, "위치 권한을 허용한 뒤 다시 알림을 설정하세요", android.widget.Toast.LENGTH_LONG).show()
                        tracking = false
                        return
                    }
                    val intent = Intent(context, TripService::class.java)
                    try { context.startForegroundService(intent) } catch (_: Exception) { }
                } else context.stopService(Intent(context, TripService::class.java))
            }
            data.has("gpsTracking") -> gps = data.optBoolean("gpsTracking")
            data.optBoolean("stop") -> {
                tracking = false; gps = false
                context.stopService(Intent(context, TripService::class.java))
            }
            data.has("widgetFavoriteCopy") -> {
                val code = data.optString("widgetFavoriteCopy")
                if (code.startsWith("LB1.") && code.length <= 150000) {
                    context.getSharedPreferences("favorites", Context.MODE_PRIVATE).edit().putString("code", code).apply()
                    context.getSystemService(android.content.ClipboardManager::class.java)
                        .setPrimaryClip(android.content.ClipData.newPlainText("LivBus", code))
                    js("window.__livBusWidgetCopied && window.__livBusWidgetCopied()")
                }
            }
            else -> TripService.receive(data)
        }
    }
}

class NativeBridge(private val context: Context) {
    @JavascriptInterface fun postMessage(raw: String) {
        if (raw.length > 200000) return
        val data = try { JSONObject(raw) } catch (_: Exception) { return }
        android.os.Handler(context.mainLooper).post { Browser.handle(context, data) }
    }
}

class MainActivity : Activity() {
    private lateinit var root: FrameLayout
    private var geoRequest: Pair<String, GeolocationPermissions.Callback>? = null
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        root = FrameLayout(this)
        setContentView(root)
        val web = Browser.view ?: createWeb().also { Browser.view = it }
        (web.parent as? ViewGroup)?.removeView(web)
        root.addView(web, FrameLayout.LayoutParams(-1, -1))
        if (web.url == null) web.loadUrl("https://${Browser.HOST}/")
        val needed = mutableListOf<String>()
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            needed.add(Manifest.permission.ACCESS_FINE_LOCATION)
            needed.add(Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        if (needed.isNotEmpty()) requestPermissions(needed.toTypedArray(), 10)
    }
    private fun createWeb(): WebView {
        val app = applicationContext
        Browser.bridge = assets.open("bridge.js").bufferedReader().use { it.readText() }
        return WebView(app).apply {
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.setGeolocationEnabled(true)
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            addJavascriptInterface(NativeBridge(app), "LivBusNative")
            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                    if (!request.isForMainFrame) return false
                    val u = request.url
                    if (u.scheme == "https" && u.host == Browser.HOST) return false
                    if (u.scheme == "https" || u.scheme == "http") {
                        try { startActivity(Intent(Intent.ACTION_VIEW, u)) } catch (_: Exception) { }
                    }
                    return true
                }
                override fun onPageFinished(view: WebView, url: String) {
                    if (Uri.parse(url).scheme == "https" && Uri.parse(url).host == Browser.HOST) {
                        view.evaluateJavascript(Browser.bridge, null)
                        view.evaluateJavascript("window.__busShowVersion && window.__busShowVersion('1.6.1')", null)
                    }
                }
            }
            webChromeClient = object : WebChromeClient() {
                override fun onGeolocationPermissionsShowPrompt(origin: String, callback: GeolocationPermissions.Callback) {
                    if (Uri.parse(origin).host != Browser.HOST) { callback.invoke(origin, false, false); return }
                    if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
                        callback.invoke(origin, true, false)
                    } else {
                        geoRequest = origin to callback
                        requestPermissions(arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION), 11)
                    }
                }
                override fun onJsAlert(view: WebView, url: String, message: String, result: JsResult): Boolean {
                    android.app.AlertDialog.Builder(this@MainActivity).setMessage(message)
                        .setPositiveButton("확인") { _, _ -> result.confirm() }
                        .setOnCancelListener { result.cancel() }.show()
                    return true
                }
                override fun onJsConfirm(view: WebView, url: String, message: String, result: JsResult): Boolean {
                    android.app.AlertDialog.Builder(this@MainActivity).setMessage(message)
                        .setPositiveButton("확인") { _, _ -> result.confirm() }
                        .setNegativeButton("취소") { _, _ -> result.cancel() }
                        .setOnCancelListener { result.cancel() }.show()
                    return true
                }
            }
        }
    }
    override fun onRequestPermissionsResult(code: Int, permissions: Array<String>, results: IntArray) {
        super.onRequestPermissionsResult(code, permissions, results)
        if (code == 11) {
            geoRequest?.let { (origin, callback) ->
                callback.invoke(origin, checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED, false)
            }
            geoRequest = null
        }
    }
    @Deprecated("Web navigation")
    override fun onBackPressed() {
        Browser.js("if(window.__busBack) window.__busBack(); else history.back()")
    }
    override fun onDestroy() {
        if (::root.isInitialized) root.removeAllViews()
        if (!Browser.tracking && isFinishing) {
            Browser.view?.destroy(); Browser.view = null
        }
        super.onDestroy()
    }
}
