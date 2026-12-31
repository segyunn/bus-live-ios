package kr.livbus.app

import android.Manifest
import android.app.*
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.*
import android.speech.tts.TextToSpeech
import android.util.Log
import org.json.JSONObject
import java.util.Locale

class TripService : Service(), LocationListener, TextToSpeech.OnInitListener {
    companion object {
        private var current: TripService? = null
        fun receive(data: JSONObject) { current?.update(data) }
        fun speak(text: String, enabled: Boolean) { if (enabled) current?.announce(text) }
        const val LIVE = "livbus_live"
        const val ALERT = "livbus_alert"
    }
    private val handler = Handler(Looper.getMainLooper())
    private lateinit var manager: NotificationManager
    private lateinit var locations: LocationManager
    private lateinit var audio: AudioManager
    private var tts: TextToSpeech? = null
    private var ready = false
    private var pending = ""
    private var wake: PowerManager.WakeLock? = null
    private var focus: AudioFocusRequest? = null
    private var lastLocation: Location? = null
    private var tripKey = ""
    private var announced = mutableSetOf<String>()
    private var lastLeft = Int.MAX_VALUE
    private var wasMoving = false
    private var lastLive = ""
    private var active = true
    private val poll = object : Runnable {
        override fun run() {
            if (!active) return
            if (Browser.gps) lastLocation?.let {
                Browser.js("window.__busTick && window.__busTick(${it.latitude},${it.longitude},${it.time},${it.accuracy})")
            } else Browser.js("window.__androidPoll && window.__androidPoll()")
            handler.postDelayed(this, 5000)
        }
    }
    override fun onCreate() {
        super.onCreate()
        current = this
        manager = getSystemService(NotificationManager::class.java)
        locations = getSystemService(LocationManager::class.java)
        audio = getSystemService(AudioManager::class.java)
        manager.createNotificationChannel(NotificationChannel(LIVE, "실시간 현황", NotificationManager.IMPORTANCE_LOW))
        manager.createNotificationChannel(NotificationChannel(ALERT, "승차·하차 알림", NotificationManager.IMPORTANCE_HIGH))
        tts = TextToSpeech(this, this)
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(100, liveNotification("LivBus", "알림을 준비하고 있어요", 0))
        } catch (e: Exception) {
            Log.w("LivBus", "Foreground service unavailable", e)
            stopSelf(); return START_NOT_STICKY
        }
        if (wake == null) {
            wake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "LivBus:trip")
            wake?.acquire()
        }
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED) {
            try {
                val provider = if (checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED &&
                    locations.isProviderEnabled(LocationManager.GPS_PROVIDER)) LocationManager.GPS_PROVIDER else LocationManager.NETWORK_PROVIDER
                locations.requestLocationUpdates(provider, 5000L, 0f, this)
            } catch (_: Exception) { }
        }
        handler.removeCallbacks(poll)
        handler.postDelayed(poll, 1000)
        return START_NOT_STICKY
    }
    override fun onLocationChanged(location: Location) { lastLocation = location }
    @Deprecated("Legacy callback") override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    override fun onProviderEnabled(provider: String) {}
    override fun onProviderDisabled(provider: String) {}
    override fun onBind(intent: Intent?): IBinder? = null
    private fun openApp(): PendingIntent = PendingIntent.getActivity(this, 0,
        Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun liveNotification(title: String, body: String, left: Int): Notification {
        val b = Notification.Builder(this, LIVE)
            .setSmallIcon(R.drawable.ic_bus)
            .setContentTitle(title).setContentText(body)
            .setContentIntent(openApp()).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_NAVIGATION)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
        if (left > 0) b.setProgress(maxOf(3, left), 0, false)
        if (Build.VERSION.SDK_INT >= 36) {
            try { b.javaClass.getMethod("setRequestPromotedOngoing", Boolean::class.javaPrimitiveType).invoke(b, true) } catch (_: Exception) { }
        }
        return b.build()
    }
    private fun alert(title: String, body: String) {
        val n = Notification.Builder(this, ALERT).setSmallIcon(R.drawable.ic_bus)
            .setContentTitle(title).setContentText(body).setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(openApp()).setAutoCancel(true).build()
        try { manager.notify(101, n) } catch (_: SecurityException) { }
    }
    private fun update(d: JSONObject) {
        if (d.optBoolean("alarmStart") || d.optBoolean("guidanceUpdate")) {
            if (d.optBoolean("sound", true)) {
                val prefix = if (d.optBoolean("alarmStart")) (if (d.optBoolean("boarding")) "승차" else "하차") + " 알림을 시작합니다." else ""
                announce(listOf(prefix, guidance(d)).filter { it.isNotBlank() }.joinToString(" "))
            }
            return
        }
        if (d.optBoolean("arrived")) {
            val body = d.optString("body")
            if (d.optBoolean("sound", true)) announce(body)
            alert(d.optString("notificationTitle", d.optString("title", "도착")), d.optString("notificationBody", body))
            return
        }
        if (!d.has("key") || !d.has("left")) return
        val key = d.optString("key")
        if (key != tripKey) {
            tripKey = key; announced.clear(); lastLeft = Int.MAX_VALUE; wasMoving = false
        }
        val left = d.optInt("left")
        val moving = d.optBoolean("moving")
        val stale = d.optBoolean("stale")
        val target = d.optString("target")
        val boarding = d.optBoolean("boarding")
        val steps = d.optJSONArray("alertSteps")
        val enabled = (0 until (steps?.length() ?: 0)).any { steps?.optInt(it) == left }
        val departure = left == 1 && moving && !wasMoving
        val event = if (left == 0) "arrived" else if (departure) "departure" else "step-$left"
        if (!stale && (left == 0 || departure || (!moving && enabled)) && announced.add(event)) {
            val title = d.optString("notificationTitle", "$target 도착")
            val body = d.optString("notificationBody", "")
            alert(title, body)
            if (d.optBoolean("sound", true)) {
                val place = if (d.optBoolean("rail")) "역" else "정류장"
                val sentence = when {
                    left == 0 -> "$target 에 도착했습니다."
                    departure -> "$target 에 곧 도착합니다."
                    else -> "$target 까지 ${when(left) { 3 -> "세"; 2 -> "두"; else -> "한" }} 개 전입니다."
                }
                announce(listOf(sentence, if (departure || left == 0) guidance(d) else "", d.optString("transferNotice")).filter { it.isNotBlank() }.joinToString(" "))
            }
        }
        lastLeft = left; wasMoving = moving
        val live = d.optBoolean("live", true)
        val title = d.optString("number") + " · " + if (left == 0) "도착" else "${left}개 전"
        val body = listOf(d.optString("status"), d.optString("eta"), guidance(d)).filter { it.isNotBlank() }.joinToString(" · ")
        val signature = "$title|$body|$live"
        if (signature != lastLive) {
            lastLive = signature
            if (live && left > 0) {
                try { manager.notify(100, liveNotification(title, body, left)) } catch (_: SecurityException) { }
            }
            getSharedPreferences("widget", MODE_PRIVATE).edit().putString("title", title).putString("body", body).apply()
            ArrivalWidget.refresh(this)
        }
        if (left == 0 && !d.optBoolean("continues")) {
            handler.postDelayed({ if (tripKey == key && lastLeft == 0) stopSelf() }, 3000)
        }
    }
    private fun guidance(d: JSONObject): String {
        val fast = d.optString("fastTransfer").takeIf { it.isNotBlank() }?.let { "빠른 환승 $it" }
            ?: d.optString("fastExit").takeIf { it.isNotBlank() }?.let { "빠른 하차 $it" }
        val door = d.optString("doorSide").takeIf { it.isNotBlank() }?.let { "내리는 문 $it" }
        return listOfNotNull(fast, door).joinToString(" ")
    }
    override fun onInit(status: Int) {
        ready = status == TextToSpeech.SUCCESS
        if (ready) {
            tts?.language = Locale.KOREAN
            if (pending.isNotEmpty()) { val text = pending; pending = ""; announce(text) }
        }
    }
    private fun allowed(): Boolean {
        if (Browser.audioMode == "always") return true
        return audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP || it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                (Build.VERSION.SDK_INT >= 31 && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
        }
    }
    private fun announce(text: String) {
        if (text.isBlank() || !allowed()) return
        if (!ready) { pending = text; return }
        val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
        focus?.let { audio.abandonAudioFocusRequest(it) }
        focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(attrs).setOnAudioFocusChangeListener { }.build()
        if (audio.requestAudioFocus(focus!!) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return
        tts?.setAudioAttributes(attrs)
        val voice = tts?.voices?.filter { it.locale.language == "ko" && !it.isNetworkConnectionRequired }
        val wanted = if (Browser.voice == "yuna") "female" else "male"
        voice?.firstOrNull { it.name.contains(wanted, ignoreCase = true) }?.let { tts?.voice = it }
        tts?.setOnUtteranceProgressListener(object : android.speech.tts.UtteranceProgressListener() {
            override fun onStart(id: String?) {}
            override fun onDone(id: String?) { handler.post { focus?.let { audio.abandonAudioFocusRequest(it) }; focus = null } }
            @Deprecated("Legacy callback") override fun onError(id: String?) { handler.post { focus?.let { audio.abandonAudioFocusRequest(it) }; focus = null } }
        })
        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, Bundle(), "livbus")
    }
    override fun onDestroy() {
        active = false; current = null
        handler.removeCallbacksAndMessages(null)
        try { locations.removeUpdates(this) } catch (_: Exception) { }
        tts?.stop(); tts?.shutdown()
        focus?.let { audio.abandonAudioFocusRequest(it) }
        if (wake?.isHeld == true) wake?.release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        getSharedPreferences("widget", MODE_PRIVATE).edit().remove("title").remove("body").apply()
        ArrivalWidget.refresh(this)
        super.onDestroy()
    }
}
