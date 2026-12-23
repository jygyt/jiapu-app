package cn.jiapu.jiapu

import android.app.*
import android.content.*
import android.os.Build
import java.util.Calendar

class Memorial : BroadcastReceiver() {
    companion object {
        const val CHANNEL = "anniversaries"
        private fun intent(c:Context, i:Int) = PendingIntent.getBroadcast(c,9300+i,Intent(c,Memorial::class.java),PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        fun schedule(c:Context, dates:List<Long>) {
            val alarm = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val times = dates.distinct().sorted().filter { it>System.currentTimeMillis() }.take(31)
            c.getSharedPreferences("local",Context.MODE_PRIVATE).edit().putStringSet("times",times.map{it.toString()}.toSet()).apply()
            for(i in 0..30){
                val pi=intent(c,i)
                if(i<times.size) alarm.set(AlarmManager.RTC_WAKEUP,times[i],pi)
                else alarm.cancel(pi)
            }
        }
    }
    override fun onReceive(c:Context, i:Intent){
        val prefs=c.getSharedPreferences("local",Context.MODE_PRIVATE)
        if(!prefs.getBoolean("notify",false)) return
        val times=prefs.getStringSet("times",emptySet()).orEmpty().mapNotNull{it.toLongOrNull()}
        if(i.action==Intent.ACTION_BOOT_COMPLETED){schedule(c,times);return}
        val now=Calendar.getInstance()
        if(times.none { val t=Calendar.getInstance().apply{timeInMillis=it};it<=now.timeInMillis && t.get(Calendar.YEAR)==now.get(Calendar.YEAR)&&t.get(Calendar.DAY_OF_YEAR)==now.get(Calendar.DAY_OF_YEAR) }) return
        val manager=c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val builder=if(Build.VERSION.SDK_INT>=26){
            manager.createNotificationChannel(NotificationChannel(CHANNEL,"家族纪念日",NotificationManager.IMPORTANCE_DEFAULT))
            Notification.Builder(c,CHANNEL)
        }else Notification.Builder(c)
        val open=PendingIntent.getActivity(c,0,Intent(c,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),PendingIntent.FLAG_IMMUTABLE)
        val n=builder.setSmallIcon(android.R.drawable.ic_menu_today).setContentTitle("家谱").setContentText("今天有家族纪念日，打开家谱查看").setContentIntent(open).setAutoCancel(true).build()
        try { manager.notify(9300,n) }catch(_:SecurityException){}
    }
}
