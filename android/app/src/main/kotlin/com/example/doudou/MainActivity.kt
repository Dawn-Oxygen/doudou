package com.example.doudou

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    /// API 29 以下写公共目录需要运行时权限；等待授权的保存请求。
    private var pendingGallerySave: PendingGallerySave? = null

    private class PendingGallerySave(
        val file: File,
        val isVideo: Boolean,
        val mime: String,
        val result: MethodChannel.Result,
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GALLERY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "save" -> handleSave(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun handleSave(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path")
        val isVideo = call.argument<Boolean>("isVideo") ?: false
        if (path.isNullOrBlank()) {
            result.error("invalid_args", "path 为空", null)
            return
        }
        // 一次只处理一个保存请求，避免授权回调串扰。
        if (pendingGallerySave != null) {
            result.error("busy", "已有保存请求等待授权", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            result.error("not_found", "文件不存在：$path", null)
            return
        }
        val mime = mimeOf(file.name, isVideo)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            saveViaMediaStore(file, isVideo, mime, result)
            return
        }
        val permission = Manifest.permission.WRITE_EXTERNAL_STORAGE
        if (
            ContextCompat.checkSelfPermission(this, permission) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            saveLegacy(file, isVideo, mime, result)
        } else {
            pendingGallerySave = PendingGallerySave(file, isVideo, mime, result)
            ActivityCompat.requestPermissions(
                this,
                arrayOf(permission),
                GALLERY_PERMISSION_REQUEST,
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != GALLERY_PERMISSION_REQUEST) return
        val pending = pendingGallerySave
        pendingGallerySave = null
        if (pending == null) return
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            saveLegacy(pending.file, pending.isVideo, pending.mime, pending.result)
        } else {
            pending.result.error("denied", "存储权限被拒绝，文件保留在应用目录", null)
        }
    }

    private fun saveViaMediaStore(
        file: File,
        isVideo: Boolean,
        mime: String,
        result: MethodChannel.Result,
    ) {
        try {
            val collection =
                if (isVideo) {
                    MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                }
            val relativeDir = if (isVideo) "Movies/抖抖" else "Pictures/抖抖"
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativeDir)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(collection, values)
            if (uri == null) {
                result.error("insert_failed", "MediaStore 插入失败", null)
                return
            }
            val stream = resolver.openOutputStream(uri)
            if (stream == null) {
                resolver.delete(uri, null, null)
                result.error("write_failed", "无法打开 MediaStore 输出流", null)
                return
            }
            stream.use { out ->
                file.inputStream().use { input -> input.copyTo(out) }
            }
            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
            result.success(true)
        } catch (e: Exception) {
            result.error("save_failed", e.message ?: "保存到相册失败", null)
        }
    }

    private fun saveLegacy(
        file: File,
        isVideo: Boolean,
        mime: String,
        result: MethodChannel.Result,
    ) {
        try {
            val base = Environment.getExternalStoragePublicDirectory(
                if (isVideo) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            )
            val dir = File(base, "抖抖").apply { mkdirs() }
            val target = file.copyTo(File(dir, file.name), overwrite = true)
            MediaScannerConnection.scanFile(this, arrayOf(target.path), arrayOf(mime), null)
            result.success(true)
        } catch (e: Exception) {
            result.error("save_failed", e.message ?: "保存到相册失败", null)
        }
    }

    private fun mimeOf(name: String, isVideo: Boolean): String {
        val dot = name.lastIndexOf('.')
        val ext = if (dot < 0) "" else name.substring(dot + 1).lowercase()
        return when (ext) {
            "mp4" -> "video/mp4"
            "mov" -> "video/quicktime"
            "webm" -> "video/webm"
            "mkv" -> "video/x-matroska"
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "heic" -> "image/heic"
            else -> if (isVideo) "video/mp4" else "image/jpeg"
        }
    }

    companion object {
        private const val GALLERY_CHANNEL = "doudou/gallery"
        private const val GALLERY_PERMISSION_REQUEST = 4201
    }
}
