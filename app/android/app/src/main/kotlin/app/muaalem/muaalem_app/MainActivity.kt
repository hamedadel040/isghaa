package app.muaalem.muaalem_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // قناة المحدّث الذاتي لنسخ التجربة (lib/app_update.dart):
        // قراءة versionCode الحقيقي ومعماريات الجهاز، وفتح مثبت
        // أندرويد على APK نزّله التطبيق وتحقق من بصمته. التثبيت
        // نفسه دائمًا بيد المستخدم في شاشة النظام.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.isghaa/updater")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getBuildInfo" -> {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            info.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            info.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionCode" to versionCode,
                                "versionName" to (info.versionName ?: ""),
                                "abis" to Build.SUPPORTED_ABIS.toList(),
                            ),
                        )
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        // أندرويد 8+: إذن «تثبيت تطبيقات غير معروفة»
                        // لهذا التطبيق شرط قبل فتح المثبت؛ إن غاب
                        // نفتح شاشته في الإعدادات ليمنحه المستخدم
                        // بنفسه ثم يعود ويضغط زر التثبيت مجددًا.
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val settings = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName"),
                            )
                            startActivity(settings)
                            result.success(true)
                            return@setMethodCallHandler
                        }
                        val file = File(path)
                        if (!file.exists()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            file,
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
