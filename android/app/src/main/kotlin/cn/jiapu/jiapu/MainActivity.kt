package cn.jiapu.jiapu

import android.graphics.BitmapFactory
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val prefs by lazy { getSharedPreferences("local", MODE_PRIVATE) }
    private var shield: android.app.Dialog? = null
    private var pending: MethodChannel.Result? = null
    private var notifications:MethodChannel.Result?=null
    override fun onRequestPermissionsResult(requestCode:Int,permissions:Array<out String>,grantResults:IntArray){
        if(requestCode!=5288){super.onRequestPermissionsResult(requestCode,permissions,grantResults);return}
        val granted=grantResults.firstOrNull()==android.content.pm.PackageManager.PERMISSION_GRANTED
        prefs.edit().putBoolean("notify",granted).apply()
        notifications?.success(granted)
        notifications=null
    }
    private var verifying = false
    private val secureFlag = android.view.WindowManager.LayoutParams.FLAG_SECURE
    private fun shieldBook() {
        if (shield != null || isFinishing || !prefs.getBoolean("lock",false)) return
        window.addFlags(secureFlag)
        val dialog = android.app.Dialog(this, android.R.style.Theme_Material_Light_NoActionBar_Fullscreen)
        dialog.window?.addFlags(secureFlag)
        dialog.setCancelable(false)
        val box = android.widget.LinearLayout(this)
        box.orientation = android.widget.LinearLayout.VERTICAL
        box.gravity = android.view.Gravity.CENTER
        box.setBackgroundColor(android.graphics.Color.rgb(248,246,239))
        box.addView(android.widget.Button(this).apply {
            text = "验证身份并打开家谱"
            setOnClickListener { verify() }
        })
        box.addView(android.widget.Button(this).apply {
            text = "退出"
            setOnClickListener { finishAndRemoveTask() }
        })
        dialog.setContentView(box)
        shield = dialog
        dialog.show()
    }

    @Suppress("DEPRECATION")
    private fun verify() {
        if (verifying) return
        val manager = getSystemService(KEYGUARD_SERVICE) as android.app.KeyguardManager
        val intent = manager.createConfirmDeviceCredentialIntent("家谱","请使用手机锁屏凭据验证身份")
        if(intent == null) {
            android.widget.Toast.makeText(this,"请先在系统设置中启用手机锁屏密码",android.widget.Toast.LENGTH_LONG).show()
            pending?.success(false)
            pending = null
            return
        }
        verifying = true
        try { startActivityForResult(intent, 5287) }
        catch (_:Exception) { verifying=false; pending?.success(false); pending=null }
    }

    override fun onCreate(state:android.os.Bundle?) { super.onCreate(state); shieldBook() }
    override fun onStop() { if(!verifying) shieldBook(); super.onStop() }
    override fun onDestroy() { shield?.dismiss(); shield=null; super.onDestroy() }
    override fun onActivityResult(requestCode:Int,resultCode:Int,data:android.content.Intent?) {
        if(requestCode!=5287) { super.onActivityResult(requestCode,resultCode,data); return }
        verifying=false
        val ok=resultCode==RESULT_OK
        if(ok && pending!=null){
            val enabled=!prefs.getBoolean("lock",false)
            prefs.edit().putBoolean("lock",enabled).apply()
            if(enabled) window.addFlags(secureFlag) else window.clearFlags(secureFlag)
        }
        if(ok){ shield?.dismiss(); shield=null } else shieldBook()
        pending?.success(ok)
        pending=null
    }
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        if(prefs.getBoolean("lock",false)) window.addFlags(secureFlag)
        MethodChannel(engine.dartExecutor.binaryMessenger,"jiapu/device").setMethodCallHandler { call,reply ->
            when(call.method){
                "geo" -> {
                    try {
                        startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW,android.net.Uri.parse("geo:0,0?q="+android.net.Uri.encode(call.arguments.toString()))))
                        reply.success(true)
                    }catch(_:Exception){reply.success(false)}
                }
                "notifications" -> reply.success(prefs.getBoolean("notify",false))
                "schedule" -> {
                    if(prefs.getBoolean("notify",false)) Memorial.schedule(this,(call.arguments as List<*>).map{(it as Number).toLong()})
                    reply.success(true)
                }
                "enable" -> {
                    val enabled=call.arguments==true
                    if(enabled && android.os.Build.VERSION.SDK_INT>=33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS")!=0){
                        notifications=reply
                        requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"),5288)
                    }else{
                        prefs.edit().putBoolean("notify",enabled).apply()
                        if(!enabled) Memorial.schedule(this,emptyList())
                        reply.success(enabled)
                    }
                }
                "locked" -> reply.success(prefs.getBoolean("lock",false))
                "toggle" -> if(verifying) reply.success(false) else { pending=reply; verify() }
                else -> reply.notImplemented()
            }
        }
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
