$ErrorActionPreference='Stop'
$env:JAVA_HOME='C:\opt\jdk'
$env:ANDROID_HOME='C:\opt\android-sdk'
$env:PUB_HOSTED_URL='https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL='https://storage.flutter-io.cn'
$env:Path="$env:JAVA_HOME\bin;C:\opt\flutter\bin;$env:ANDROID_HOME\platform-tools;$env:Path"
$env:GRADLE_USER_HOME=(Join-Path $PSScriptRoot '.gradle-cache')
Push-Location $PSScriptRoot
try {
 flutter pub get
 if ($LASTEXITCODE) {throw 'pub get failed'}
 flutter test --no-pub
 if ($LASTEXITCODE) {throw 'Tests failed'}
 $manifest = Select-String -Path pubspec.yaml -Pattern '^version:\s*([^+\s]+)\+(\d+)'
 if (!$manifest) {throw 'Missing app version'}
 $props = (Resolve-Path android/local.properties).Path
 $raw = [IO.File]::ReadAllText($props)
 foreach ($item in @(@('versionName',1),@('versionCode',2))) {
   $key = 'flutter.' + $item[0]
   $pattern = '(?m)^' + [regex]::Escape($key) + '=[^\r\n]*'
   $value = $key + '=' + $manifest.Matches[0].Groups[$item[1]].Value
   if ($raw -match $pattern) { $raw = $raw -replace $pattern,$value } else { $raw += "`n$value`n" }
 }
 [IO.File]::WriteAllText($props,$raw)
 & C:\opt\gradle-9.5.0\bin\gradle.bat -p android assembleDebug --max-workers=4
 if ($LASTEXITCODE) {throw 'Android build failed'}
 $versionLine = Select-String -Path pubspec.yaml -Pattern '^version:\s*([^+\s]+)\+(\d+)'
 if (!$versionLine) {throw 'Missing app version'}
 $version = $versionLine.Matches[0].Groups[1].Value
 $code = $versionLine.Matches[0].Groups[2].Value
 $dest = Join-Path $PSScriptRoot 'release'
 New-Item -ItemType Directory -Force -Path $dest | Out-Null
 $apk = Join-Path $dest "jiapu-$version-debug.apk"
 $source = 'build/app/outputs/apk/debug/app-debug.apk'
 $aapt = Join-Path $env:ANDROID_HOME 'build-tools\36.0.0\aapt.exe'
 $info = (& $aapt dump badging $source | Select-Object -First 1)
 if (!$info -or !$info.Contains("versionName='$version'") -or !$info.Contains("versionCode='$code'")) {throw 'APK version mismatch'}
 Copy-Item -LiteralPath $source -Destination $apk -Force
 if ((Get-FileHash $source).Hash -ne (Get-FileHash $apk).Hash) {throw 'APK copy failed'}
 Write-Host "APK  $apk"
} finally {Pop-Location}


