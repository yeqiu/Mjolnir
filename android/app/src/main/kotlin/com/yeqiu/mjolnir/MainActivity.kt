package com.yeqiu.mjolnir

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.os.Build
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "com.yeqiu.mjolnir/service"
    private val mediaWorker = Executors.newFixedThreadPool(3)
    private var permissionResult: MethodChannel.Result? = null
    private val permissionRequest = 4131

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "openDeveloperSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS))
                        result.success(true)
                    } catch (error: Exception) { result.error("settings", error.message, null) }
                }
                "getLinkToken" -> result.success(getSharedPreferences("desktop_link", MODE_PRIVATE).getString("token", null))
                "toast" -> {
                    Toast.makeText(this, call.argument<String>("message") ?: "", Toast.LENGTH_LONG).show()
                    result.success(null)
                }
                "requestMediaPermission" -> requestMediaPermission(result)
                "listMedia" -> background(result) { listMedia() }
                "mediaThumbnail" -> {
                    val id = call.argument<String>("id")?.toLongOrNull()
                    val type = call.argument<String>("type")
                    if (id == null || id < 0 || (type != "image" && type != "video")) {
                        result.error("media", "无效图片或视频", null)
                    } else background(result) {
                        val uri = ContentUris.withAppendedId(if (type == "video") MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                        try {
                            val bitmap = contentResolver.loadThumbnail(uri, Size(240, 240), null)
                            try {
                                ByteArrayOutputStream().use { stream ->
                                    bitmap.compress(Bitmap.CompressFormat.JPEG, 80, stream)
                                    stream.toByteArray()
                                }
                            } finally { bitmap.recycle() }
                        } catch (_: Exception) { null }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun has(permission: String) = checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun mediaAccess(): String {
        if (Build.VERSION.SDK_INT >= 33) {
            if (has(Manifest.permission.READ_MEDIA_IMAGES) && has(Manifest.permission.READ_MEDIA_VIDEO)) return "full"
            if (has(Manifest.permission.READ_MEDIA_IMAGES) || has(Manifest.permission.READ_MEDIA_VIDEO) ||
                (Build.VERSION.SDK_INT >= 34 && has(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED))) return "partial"
            return "denied"
        }
        return if (has(Manifest.permission.READ_EXTERNAL_STORAGE)) "full" else "denied"
    }

    private fun requestMediaPermission(result: MethodChannel.Result) {
        if (mediaAccess() == "full") { result.success("full"); return }
        if (permissionResult != null) { result.error("permission", "正在申请相册权限", null); return }
        val permissions = when {
            Build.VERSION.SDK_INT >= 34 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
            Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
            else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        permissionResult = result
        requestPermissions(permissions, permissionRequest)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequest) {
            permissionResult?.success(mediaAccess())
            permissionResult = null
        }
    }

    private fun listMedia(): List<Map<String, Any?>> {
        if (mediaAccess() == "denied") throw SecurityException("请授予图片和视频读取权限")
        val items = mutableListOf<Map<String, Any?>>()
        for (video in listOf(false, true)) {
            val type = if (video) "video" else "image"
            val uri = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val projection = mutableListOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.MIME_TYPE, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_ADDED)
            if (video) projection.add(MediaStore.Video.VideoColumns.DURATION)
            try {
                contentResolver.query(uri, projection.toTypedArray(), null, null, "${MediaStore.MediaColumns.DATE_ADDED} DESC")?.use { cursor ->
                    while (cursor.moveToNext()) {
                        val id = cursor.getLong(0).toString()
                        items.add(mapOf("id" to id, "name" to (cursor.getString(1)?.takeIf { it.isNotBlank() } ?: "media_$id"),
                            "mime" to (cursor.getString(2)?.takeIf { it.startsWith("$type/") } ?: "$type/*"),
                            "type" to type, "size" to cursor.getLong(3).coerceAtLeast(0),
                            "date" to cursor.getLong(4).coerceAtLeast(0), "duration" to if (video) cursor.getLong(5).coerceAtLeast(0) else null))
                    }
                }
            } catch (error: SecurityException) {
                if (mediaAccess() == "full") throw error
                // Android 13 may grant only one of the two media permissions.
            }
        }
        return items.sortedByDescending { it["date"] as Long }
    }

    private fun background(result: MethodChannel.Result, action: () -> Any?) {
        mediaWorker.execute {
            try {
                val value = action()
                runOnUiThread { result.success(value) }
            } catch (error: Exception) {
                runOnUiThread { result.error("media", error.message ?: "读取手机相册失败", null) }
            }
        }
    }

    override fun onDestroy() {
        mediaWorker.shutdownNow()
        super.onDestroy()
    }
}
