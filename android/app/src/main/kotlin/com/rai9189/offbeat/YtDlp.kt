package com.rai9189.offbeat

import android.content.Context
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import com.yausername.youtubedl_android.YoutubeDL
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * What yt-dlp needs to run on the phone: Python and QuickJS, from the
 * youtubedl-android library. yt-dlp itself is fetched, checked and run by
 * lib/services/downloader.dart, the same as on the laptop.
 */
object YtDlp {
    private val main = Handler(Looper.getMainLooper())

    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Unpacks Python the first time, which takes some seconds.
            "prepare" -> Thread {
                try {
                    YoutubeDL.init(context)
                    val programs = context.applicationInfo.nativeLibraryDir
                    val python = File(
                        context.noBackupFilesDir,
                        "${YoutubeDL.baseName}/packages/python/usr",
                    )
                    val paths = mapOf(
                        "python" to "$programs/libpython.so",
                        "quickjs" to "$programs/libqjs.so",
                        "home" to python.path,
                    )
                    main.post { result.success(paths) }
                } catch (e: Throwable) {
                    // Errors too: failing to search must not close the app.
                    main.post { result.error("failed", "$e", null) }
                }
            }.start()
            // Mobile data, or a Wi-Fi marked as costing money.
            "metered" -> result.success(
                context.getSystemService(ConnectivityManager::class.java)
                    .isActiveNetworkMetered,
            )
            else -> result.notImplemented()
        }
    }
}
