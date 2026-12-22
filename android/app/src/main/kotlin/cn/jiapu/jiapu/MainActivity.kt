package cn.jiapu.jiapu

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "jiapu/ocr").setMethodCallHandler { call, reply ->
            if (call.method != "recognize") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.arguments as? ByteArray
            if (bytes == null) {
                reply.error("input", "请选择图片", null)
                return@setMethodCallHandler
            }
            try {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    ?: throw IllegalArgumentException("无法解码图片")
                val client = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                client.process(InputImage.fromBitmap(bitmap, 0))
                    .addOnSuccessListener { reply.success(it.text) }
                    .addOnFailureListener { reply.error("ocr", "本机识别失败", null) }
                    .addOnCompleteListener { client.close(); bitmap.recycle() }
            } catch (e: Exception) {
                reply.error("input", "图片处理失败", null)
            }
        }
    }
}
