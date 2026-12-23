import 'package:flutter_test/flutter_test.dart';
import 'package:jiapu/book.dart';
import 'package:jiapu/calendar.dart';
void main(){
 test('错误农历回退公历，正确农历不重复提醒',(){
 final b=Book('谱');final p=b.add('陈','')..info={'state':'在世','birth':'1980-01-03','lunarBirth':'1980-13-01'};
 expect(events(b,DateTime(2025,1,1)).single.day,DateTime.utc(2025,1,3));
 p.info['lunarBirth']='1980-06-01';expect(events(b,DateTime(2025,1,1)),isEmpty);
 });
 test('改名同步关联，解除婚姻清除双向状态',(){
 final b=Book('谱');final p=b.add('旧名','');final q=b.add('乙','',p,0);
 q.info['婚姻 · ${p.id}']='旧名 · 离异 · 旧名';
 p.info['marriage:${q.id}']='离异';
 b.rename(p,'新名');
 expect(q.info.values.single,'新名 · 离异 · 旧名');
 b.unlink(b.links.single);
 expect(q.info,isEmpty);expect(p.info,isEmpty);expect(b.links,isEmpty);
 });
}
