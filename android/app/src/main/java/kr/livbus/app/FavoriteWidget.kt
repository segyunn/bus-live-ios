package kr.livbus.app

import android.app.Activity
import android.app.AlertDialog
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.util.Base64
import android.widget.RemoteViews
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

private fun favorites(context: Context): List<JSONObject> {
    return try {
        val code = context.getSharedPreferences("favorites", Context.MODE_PRIVATE).getString("code", "") ?: ""
        if (!code.startsWith("LB1.") || code.length > 150000) return emptyList()
        val arr = JSONArray(String(Base64.decode(code.substring(4), Base64.DEFAULT), Charsets.UTF_8))
        (0 until minOf(arr.length(), 100)).mapNotNull { arr.optJSONObject(it) }
    } catch (_: Exception) { emptyList() }
}

class FavoriteConfigActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        val id = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) { finish(); return }
        val list = favorites(this)
        if (list.isEmpty()) {
            AlertDialog.Builder(this).setMessage("LivBus 앱 설정에서 위젯용 즐겨찾기 목록을 복사한 뒤 다시 추가하세요.")
                .setPositiveButton("앱 열기") { _, _ -> startActivity(Intent(this, MainActivity::class.java)); finish() }
                .setOnCancelListener { finish() }.show()
            return
        }
        AlertDialog.Builder(this).setTitle("즐겨찾기 선택")
            .setItems(list.map { it.optString("label") }.toTypedArray()) { _, index ->
                getSharedPreferences("favorite_widgets", MODE_PRIVATE).edit()
                    .putString(id.toString(), list[index].optString("id")).apply()
                sendBroadcast(Intent(this, FavoriteWidget::class.java).setAction(AppWidgetManager.ACTION_APPWIDGET_UPDATE)
                    .putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, intArrayOf(id)))
                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                finish()
            }.setOnCancelListener { finish() }.show()
    }
}

class FavoriteWidget : AppWidgetProvider() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != AppWidgetManager.ACTION_APPWIDGET_UPDATE) { super.onReceive(context, intent); return }
        val ids = intent.getIntArrayExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS) ?: return
        val pending = goAsync()
        thread {
            try {
                val manager = AppWidgetManager.getInstance(context)
                val list = favorites(context)
                val prefs = context.getSharedPreferences("favorite_widgets", Context.MODE_PRIVATE)
                ids.forEach { id ->
                    val favorite = list.firstOrNull { it.optString("id") == prefs.getString(id.toString(), "") }
                    val views = RemoteViews(context.packageName, R.layout.widget)
                    views.setTextViewText(R.id.widget_title, favorite?.optString("label") ?: "LivBus")
                    val body = if (favorite == null) "즐겨찾기를 다시 연결하세요" else try {
                        arrival(favorite)
                    } catch (_: Exception) { "도착 정보 확인 실패" }
                    views.setTextViewText(R.id.widget_status, body)
                    views.setOnClickPendingIntent(R.id.widget_title, PendingIntent.getActivity(context, id,
                        Intent(context, MainActivity::class.java), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                    manager.updateAppWidget(id, views)
                }
            } finally { pending.finish() }
        }
    }
    private fun fetch(path: String, query: Map<String, String>): JSONObject {
        val uri = Uri.Builder().scheme("https").authority(Browser.HOST).path(path)
        query.forEach { (k, v) -> uri.appendQueryParameter(k, v) }
        val conn = URL(uri.build().toString()).openConnection() as HttpURLConnection
        conn.connectTimeout = 7000; conn.readTimeout = 7000
        try { return JSONObject(conn.inputStream.bufferedReader().use { it.readText() }) }
        finally { conn.disconnect() }
    }
    private fun arrival(f: JSONObject): String {
        val rail = f.optString("kind") == "metro"
        val line = f.optString("route").trim()
        val result = if (rail) fetch("/api/metro", mapOf("action" to "arrival", "station" to f.optString("station")))
        else {
            val city = f.optString("city")
            var stop = f.optString("stop")
            if (stop.isBlank() && f.has("targetOrd")) {
                val stations = fetch("/api/bus", mapOf("action" to "stations", "cityCode" to city, "routeId" to f.optString("routeId")))
                    .optJSONArray("items") ?: JSONArray()
                for (i in 0 until stations.length()) {
                    val st = stations.optJSONObject(i) ?: continue
                    if (st.optInt("ord") == f.optInt("targetOrd")) {
                        stop = st.optString(if (city == "SEOUL") "ars_id" else "node_id"); break
                    }
                }
            }
            if (stop.isBlank()) return "정류장 정보 없음"
            fetch("/api/bus", mapOf("action" to "stopArrivals", "cityCode" to city, "stopId" to stop))
        }
        val rows = result.optJSONArray(if (rail) "rows" else "items") ?: return "도착 정보 없음"
        val lines = mutableListOf<String>()
        for (i in 0 until rows.length()) {
            val row = rows.optJSONObject(i) ?: continue
            if (rail && line.isNotBlank() && row.optString("line").replace(" ", "") != line.replace(" ", "")) continue
            if (!rail && f.optString("routeId").isNotBlank() && row.optString("routeId") != f.optString("routeId")) continue
            if (rail) {
                val seconds = row.optDouble("seconds", -1.0) - (System.currentTimeMillis() - row.optLong("at")) / 1000.0
                if (seconds >= 0 && seconds < 3600) lines.add("${row.optString("end")} · ${maxOf(1, (seconds / 60).toInt())}분")
            } else {
                val rem = row.optInt("rem", -1)
                if (rem >= 0) lines.add("${row.optString("routeNo")}번 · ${rem}개 전")
            }
            if (lines.size >= 3) break
        }
        return lines.joinToString("\n").ifBlank { "도착 정보 없음" }
    }
}
