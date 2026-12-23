part of 'main.dart';
const device=MethodChannel('jiapu/device');
extension Desk on _HomeState{
Future<void> security()async{
 final enabled=await device.invokeMethod<bool>('locked')??false;
 if(!await confirm(enabled?'关闭应用锁？之后可直接打开家谱。':'启用应用锁后，打开应用或从后台返回需要验证手机锁屏凭据，同时限制截屏。请保留手机锁屏密码。此功能不会加密数据库。'))return;
 final ok=await device.invokeMethod<bool>('toggle');
 toast(ok==true?(enabled?'应用锁已关闭':'应用锁已开启'):'未完成验证，设置未更改');
}
}
