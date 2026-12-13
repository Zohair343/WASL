package app.wasl

import android.database.sqlite.SQLiteDatabase
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // One-time import of data written by the previous React Native build of WASL
        // (React Native AsyncStorage keeps its values in the app's "RKStorage" SQLite database).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.wasl/legacy_storage").setMethodCallHandler { call, result ->
            if (call.method == "readLegacyStorage") {
                val prefix = call.argument<String>("prefix") ?: ""
                result.success(readAsyncStorage(prefix))
            } else {
                result.notImplemented()
            }
        }
    }

    private fun readAsyncStorage(prefix: String): Map<String, String> {
        val out = HashMap<String, String>()
        try {
            val file: File = getDatabasePath("RKStorage")
            if (!file.exists()) return out
            val db = SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY)
            db.use {
                it.rawQuery("SELECT key, value FROM catalystLocalStorage WHERE key LIKE ?", arrayOf("$prefix%")).use { c ->
                    while (c.moveToNext()) {
                        val k = c.getString(0)
                        val v = c.getString(1)
                        if (k != null && v != null) out[k] = v
                    }
                }
            }
        } catch (e: Exception) {
            // no legacy data, or the database is not readable: start fresh
        }
        return out
    }
}
