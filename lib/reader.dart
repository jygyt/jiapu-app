part of 'main.dart';
extension Reader on _HomeState{
 Future<void> calendarPage(bool history)async{
 final b=book!;
 final rows=events(b,DateTime.now(),history:history);
 final ages=<String,int>{};
 for(final p in b.people.where((p)=>p.info['state']=='在世')){
 final n=int.tryParse((p.info['birth']??'').split(RegExp(r'[-年/.]')).first);
 final age=n==null?null:DateTime.now().year-n;
 final group=age==null||age<0?'待补充':age<18?'未满18岁':age<60?'18至59岁':'60岁及以上';
 ages[group]=(ages[group]??0)+1;
 }
 final picked=await Navigator.push<Person>(context,MaterialPageRoute(builder:(c)=>Scaffold(
 appBar:AppBar(title:Text(history?'家族时间轴':'近期纪念日')),
 body:ListView.builder(padding:const EdgeInsets.all(16),itemCount:rows.length+1,itemBuilder:(_,i){
 if(i==0)return panel(history?'共 ${rows.length} 条':'今天及未来 30 天',[
 Text(history?'收录可识别公历日期的生卒、大事记、迁徙和祭祖记录。':'在世成员生日和已故成员忌日。优先使用数字农历年月日，闰月仅在对应闰月提醒。'),
 if(!history&&ages.isNotEmpty)Text('在世成员 · 按出生年份估算\n${ages.entries.map((e)=>"${e.key} ${e.value} 人").join("　")}'),
 if(rows.isEmpty)const Text('暂无符合条件的记录')]);
 final e=rows[i-1];
 return ListTile(leading:Icon(history?Icons.history:Icons.event_outlined,color:pine),title:Text(e.title),subtitle:Text(e.detail),onTap:e.person==null?null:()=>Navigator.pop(c,e.person));
 }))));
 if(picked!=null && mounted)await open(picked);
 }
}
