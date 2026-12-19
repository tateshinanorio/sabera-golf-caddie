package jp.jig.glasses.sample.flutter.glasses_sdk_flutter_sample

import android.app.Activity
import android.util.Log
import app.jigglass.glass.CommandManager
import app.jigglass.glass.GlassClient
import app.jigglass.glass.GlassManager
import app.jigglass.glass.getGlassManager
import app.jigglass.glass.captureScreenshot
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class GlassesSdkPlugin(private val activity: Activity) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private val scope = CoroutineScope(Dispatchers.Main + SupervisorJob())
    private lateinit var manager: GlassManager
    private var currentClient: GlassClient? = null
    private var commandManager: CommandManager? = null

    // EventChannel sinks
    private var connectionSink: EventChannel.EventSink? = null
    private var gestureSink: EventChannel.EventSink? = null
    private var imuSink: EventChannel.EventSink? = null
    private var imuJob: Job? = null
    private var imuWanted = true
    private var imuLastEmit = 0L
    private var imuCount = 0

    // Collection jobs
    private var connectionJob: Job? = null
    private var gestureJob: Job? = null

    fun initialize() {
        // Glass screenshots (SDK 1.3.1) need development mode + device-log subscription before connecting.
        app.jigglass.glass.GlassesSDK.setProd(false)
        app.jigglass.glass.GlassesSDK.setSubscribeDeviceLogOnConnect(true)
        manager = getGlassManager(activity.applicationContext)
        startConnectionMonitoring()
    }

    fun dispose() {
        connectionJob?.cancel()
        gestureJob?.cancel()
        imuJob?.cancel()
        try { commandManager?.stopImuData() } catch (_: Throwable) {}
        scope.cancel()
    }

    private fun startConnectionMonitoring() {
        connectionJob?.cancel()
        connectionJob = scope.launch {
            manager.connectedDevice.collect { client ->
                currentClient = client

                if (client != null) {
                    commandManager = client.createCommandManager()
                    startGestureMonitoring()
                    if (imuWanted) startImuMonitoring()
                } else {
                    gestureJob?.cancel()
                    imuJob?.cancel()
                    commandManager = null
                }

                withContext(Dispatchers.Main) {
                    connectionSink?.success(
                        mapOf(
                            "connected" to (client != null),
                            "deviceId" to client?.deviceIdentifier,
                            "deviceName" to client?.deviceName,
                        ),
                    )
                }
            }
        }
    }

    private fun startGestureMonitoring() {
        gestureJob?.cancel()
        val cm = commandManager ?: return
        gestureJob = scope.launch {
            cm.gestureEvents.collect { gesture ->
                withContext(Dispatchers.Main) {
                    gestureSink?.success(mapOf("type" to gesture.name))
                }
            }
        }
    }

    private fun startImuMonitoring() {
        imuJob?.cancel()
        val cm = commandManager ?: return
        imuJob = scope.launch {
            try { cm.startImuData() } catch (e: Throwable) { Log.w("SaberaImu", "start failed", e) }
            cm.imuData.collect { d ->
                val now = d.timestampMs
                if (now - imuLastEmit < 20) return@collect // <=50Hz
                imuLastEmit = now
                imuCount++
                val g = 9.80665 / 1000.0
                val m = mapOf(
                    "ax" to d.accelXMilliG * g, "ay" to d.accelYMilliG * g, "az" to d.accelZMilliG * g,
                    "gx" to d.gyroXDps.toDouble(), "gy" to d.gyroYDps.toDouble(), "gz" to d.gyroZDps.toDouble(),
                    "t" to now,
                    "sdkPitch" to d.pitchDegrees.toDouble(), "sdkYaw" to d.yawDegrees.toDouble(),
                )
                if (imuCount % 25 == 0) Log.d("SaberaImu", "a=(${d.accelXMilliG},${d.accelYMilliG},${d.accelZMilliG})mG g=(${d.gyroXDps},${d.gyroYDps},${d.gyroZDps}) pitch=${d.pitchDegrees} yaw=${d.yawDegrees} t=$now")
                imuSink?.success(m)
            }
        }
    }

    // MethodChannel.MethodCallHandler
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                result.success(null)
            }

            "startImu" -> {
                imuWanted = true
                startImuMonitoring()
                result.success(null)
            }

            "stopImu" -> {
                imuWanted = false
                imuJob?.cancel()
                try { commandManager?.stopImuData() } catch (_: Throwable) {}
                result.success(null)
            }

            "showSelectionDialog" -> {
                scope.launch {
                    try {
                        val client = manager.showAutomaticSelectionDialog(activity)
                        if (client != null) {
                            result.success(
                                mapOf(
                                    "deviceId" to client.deviceIdentifier,
                                    "deviceName" to client.deviceName,
                                ),
                            )
                        } else {
                            result.success(null)
                        }
                    } catch (e: Throwable) {
                        result.error("SCAN_ERROR", e.message, null)
                    }
                }
            }

            "connect" -> {
                val deviceId = call.argument<String>("deviceId")
                if (deviceId == null) {
                    result.error("INVALID_ARGS", "deviceId is required", null)
                    return
                }
                scope.launch {
                    try {
                        val client = manager.createClientFromDeviceID(deviceId)
                        if (client != null) {
                            manager.connect(client)
                            result.success(null)
                        } else {
                            result.error("DEVICE_NOT_FOUND", "Device not found: $deviceId", null)
                        }
                    } catch (e: Throwable) {
                        result.error("CONNECT_ERROR", e.message, null)
                    }
                }
            }

            "disconnect" -> {
                scope.launch {
                    try {
                        currentClient?.let { manager.disconnect(it) }
                        result.success(null)
                    } catch (e: Throwable) {
                        result.error("DISCONNECT_ERROR", e.message, null)
                    }
                }
            }

            // Page navigation
            "enterHomePage" -> runCommand(result) { it.enterHomePage() }
            "enterTeleprompterPage" -> runCommand(result) { it.enterTeleprompterPage() }
            "enterTranslatePage" -> runCommand(result) { it.enterTranslatePage() }

            // Canvas (radar gauges)
            "sendCanvasImage" -> {
                val id = call.argument<Int>("id") ?: 0
                val x = call.argument<Int>("x") ?: 0
                val y = call.argument<Int>("y") ?: 0
                val w = call.argument<Int>("w") ?: 0
                val h = call.argument<Int>("h") ?: 0
                val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                runCommand(result) { it.sendCanvasImage(id, x, y, w, h, bytes) }
            }
            "sendCanvasTexts" -> {
                val list = call.argument<List<Map<String, Any?>>>("elements") ?: emptyList()
                val els = list.map {
                    CommandManager.CanvasElement(
                        (it["id"] as Number).toInt(), (it["x"] as Number).toInt(),
                        (it["y"] as Number).toInt(), (it["w"] as Number).toInt(),
                        (it["h"] as Number).toInt(), (it["text"] as? String) ?: ""
                    )
                }
                val initial = call.argument<Boolean>("initial") ?: false
                runCommand(result) { if (initial) it.sendCanvas(els) else it.sendCanvasElements(els) }
            }
            "removeCanvasImage" -> {
                val id = call.argument<Int>("id") ?: 0
                runCommand(result) { it.removeCanvasImage(id) }
            }
            "clearCanvas" -> runCommand(result) { it.clearCanvas() }
            "closeCanvas" -> runCommand(result) { it.closeCanvas() }

            // Content sending
            "sendTeleprompterContent" -> {
                val content = call.argument<String>("content") ?: ""
                runCommand(result) { it.sendTeleprompterContent(content) }
            }
            // Official teleprompter controls (scroll start/pause, elapsed time)
            "sendTeleprompterStatus" -> {
                val st = app.jigglass.glass.CommandManager.TeleprompterStatus.valueOf(call.argument<String>("status") ?: "STARTED")
                val md = app.jigglass.glass.CommandManager.TeleprompterMode.valueOf(call.argument<String>("mode") ?: "TELEPROMPT")
                runCommand(result) { it.sendTeleprompterStatus(st, md) }
            }
            "sendTeleprompterTime" -> {
                val t = call.argument<String>("time") ?: ""
                runCommand(result) { it.sendTeleprompterTime(t) }
            }
            "sendAIContent" -> {
                val content = call.argument<String>("content") ?: ""
                runCommand(result) { it.sendAiChatText(content) }
            }
            "sendTranslateContent" -> {
                val content = call.argument<String>("content") ?: ""
                runCommand(result) { it.sendTranslateContent(content) }
            }
            "sendTranslateLanguage" -> {
                val source = call.argument<String>("source") ?: ""
                val target = call.argument<String>("target") ?: ""
                runCommand(result) { it.sendTranslateLanguage(source, target) }
            }

            "captureScreenshot" -> {
                val client = currentClient
                if (client == null) {
                    result.error("NOT_CONNECTED", "No device connected", null)
                } else {
                    scope.launch {
                        try {
                            val raw = withContext(Dispatchers.IO) { client.captureScreenshot() } ?: throw IllegalStateException("null screenshot")
                            val head = raw.take(16).joinToString(" ") { "%02x".format(it) }
                            Log.i("GlassSS", "bytes=${raw.size} head=$head")
                            val out = withContext(Dispatchers.IO) { toPngIfNeeded(raw) }
                            result.success(out)
                        } catch (e: Throwable) {
                            Log.e("GlassSS", "capture failed", e)
                            result.error("SCREENSHOT_ERROR", e.toString(), null)
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun toPngIfNeeded(raw: ByteArray): ByteArray {
        if (raw.size > 4 && raw[0] == 0x89.toByte() && raw[1] == 0x50.toByte()) return raw
        // SABERA H1 returns the frame as raw 8-bit gray, 640x480 (verified 2026-12-19).
        if (raw.size == 640 * 480) {
            val px = IntArray(raw.size) { val v = raw[it].toInt() and 0xFF; (0xFF shl 24) or (v shl 16) or (v shl 8) or v }
            val gray = android.graphics.Bitmap.createBitmap(px, 640, 480, android.graphics.Bitmap.Config.ARGB_8888)
            val out = java.io.ByteArrayOutputStream()
            gray.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
            return out.toByteArray()
        }
        val bmp = android.graphics.BitmapFactory.decodeByteArray(raw, 0, raw.size)
        if (bmp != null) {
            val bos = java.io.ByteArrayOutputStream()
            bmp.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, bos)
            return bos.toByteArray()
        }
        return raw
    }

    private fun runCommand(result: MethodChannel.Result, block: (CommandManager) -> Unit) {
        val cm = commandManager
        if (cm == null) {
            result.error("NOT_CONNECTED", "No device connected", null)
            return
        }
        try {
            block(cm)
            result.success(null)
        } catch (e: Throwable) {
            result.error("COMMAND_ERROR", e.message, null)
        }
    }

    // EventChannel.StreamHandler — connectionState
    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        connectionSink = events
        val client = currentClient
        events?.success(
            mapOf(
                "connected" to (client != null),
                "deviceId" to client?.deviceIdentifier,
                "deviceName" to client?.deviceName,
            ),
        )
    }

    override fun onCancel(arguments: Any?) {
        connectionSink = null
    }

    val gestureStreamHandler =
        object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                gestureSink = events
            }

            override fun onCancel(arguments: Any?) {
                gestureSink = null
            }
        }

    val imuStreamHandler =
        object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                imuSink = events
            }

            override fun onCancel(arguments: Any?) {
                imuSink = null
            }
        }
}
