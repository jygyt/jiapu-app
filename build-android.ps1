param(
  [ValidateSet('release', 'debug')]
  [string]$Mode = 'release',
  [string]$UpdateBaseUrl = '',
  [string]$AppSlug = '',
  [switch]$AllowHttpUpdate,
  [switch]$Publish,
  [ValidateSet('beta', 'stable')]
  [string]$Channel = 'beta',
  [Nullable[bool]]$UpdateEnabled = $null,
  [switch]$ForceUpdate,
  [Nullable[int]]$MinSupportedCode = $null,
  [string]$Changelog = '',
  [string]$ChangelogFile = '',
  [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'

function Read-DotEnvFile {
  param([string]$Path)
  $map = @{}
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    return $map
  }
  $lines = [IO.File]::ReadAllLines($Path, [System.Text.Encoding]::UTF8)
  foreach ($rawLine in $lines) {
    $line = $rawLine.Trim()
    if (-not $line -or $line.StartsWith('#')) {
      continue
    }
    $eqIndex = $line.IndexOf('=')
    if ($eqIndex -le 0) {
      continue
    }
    $key = $line.Substring(0, $eqIndex).Trim()
    $val = $line.Substring($eqIndex + 1).Trim()
    if ($val.Length -ge 2) {
      if (($val.StartsWith('"') -and $val.EndsWith('"')) -or
          ($val.StartsWith("'") -and $val.EndsWith("'"))) {
        $val = $val.Substring(1, $val.Length - 2)
      }
    }
    $map[$key] = $val
  }
  return $map
}

function Resolve-Setting {
  param(
    [string]$ParamValue,
    [string]$EnvName,
    [hashtable]$DotEnv,
    [string]$DefaultValue = ''
  )
  if (-not [string]::IsNullOrWhiteSpace($ParamValue)) {
    return $ParamValue.Trim()
  }
  $envVal = [Environment]::GetEnvironmentVariable($EnvName)
  if (-not [string]::IsNullOrWhiteSpace($envVal)) {
    return $envVal.Trim()
  }
  if ($DotEnv.ContainsKey($EnvName) -and -not [string]::IsNullOrWhiteSpace([string]$DotEnv[$EnvName])) {
    return ([string]$DotEnv[$EnvName]).Trim()
  }
  return $DefaultValue
}

if ($Publish -and $Mode -ne 'release') {
  throw 'Refusing to publish a debug APK. Run with -Mode release (the default).'
}

if ($null -ne $MinSupportedCode -and $MinSupportedCode -le 0) {
  throw "MinSupportedCode must be a positive integer, got: $MinSupportedCode"
}

$dotEnvPath = Join-Path $PSScriptRoot '.env.publish'
$dotEnv = Read-DotEnvFile -Path $dotEnvPath

$UpdateBaseUrl = Resolve-Setting -ParamValue $UpdateBaseUrl -EnvName 'JIAPU_UPDATE_BASE_URL' -DotEnv $dotEnv
$AppSlug = Resolve-Setting -ParamValue $AppSlug -EnvName 'JIAPU_UPDATE_APP_SLUG' -DotEnv $dotEnv -DefaultValue 'jiapu'
$PublishUrl = Resolve-Setting -ParamValue '' -EnvName 'JIAPU_PUBLISH_URL' -DotEnv $dotEnv -DefaultValue $UpdateBaseUrl
$PublishToken = Resolve-Setting -ParamValue '' -EnvName 'JIAPU_PUBLISH_TOKEN' -DotEnv $dotEnv

if ($AppSlug -notmatch '^[a-zA-Z0-9_-]+$') {
  throw "Invalid AppSlug '$AppSlug'. Expected only letters, digits, '_', or '-'."
}

if ($ChangelogFile) {
  if ($Changelog) {
    throw 'Specify either -Changelog or -ChangelogFile, not both.'
  }
  if (-not (Test-Path -LiteralPath $ChangelogFile -PathType Leaf)) {
    throw "Changelog file not found: $ChangelogFile"
  }
  $resolvedChangelogPath = (Resolve-Path -LiteralPath $ChangelogFile).Path
  $Changelog = [IO.File]::ReadAllText($resolvedChangelogPath, [System.Text.Encoding]::UTF8)
}

if ($Publish) {
  if ([string]::IsNullOrWhiteSpace($PublishUrl)) {
    throw 'Publish requires JIAPU_PUBLISH_URL or JIAPU_UPDATE_BASE_URL (or -UpdateBaseUrl).'
  }
  if ([string]::IsNullOrWhiteSpace($PublishToken)) {
    throw 'Publish requires JIAPU_PUBLISH_TOKEN in environment or .env.publish.'
  }
  if (-not $AllowHttpUpdate -and -not $PublishUrl.StartsWith('https://', [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing insecure publish URL '$PublishUrl'. Use https:// or pass -AllowHttpUpdate for local testing."
  }
}

$env:JAVA_HOME = 'C:\opt\jdk'
$env:ANDROID_HOME = 'C:\opt\android-sdk'
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:Path = "$env:JAVA_HOME\bin;C:\opt\flutter\bin;$env:ANDROID_HOME\platform-tools;$env:Path"
$env:GRADLE_USER_HOME = (Join-Path $PSScriptRoot '.gradle-cache')

Push-Location $PSScriptRoot
try {
  flutter pub get
  if ($LASTEXITCODE) { throw 'pub get failed' }

  if (-not $SkipTests) {
    flutter test --no-pub
    if ($LASTEXITCODE) { throw 'Tests failed' }
  }

  $manifest = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*([^+\s]+)\+(\d+)'
  if (-not $manifest) { throw 'Missing app version in pubspec.yaml' }
  $version = $manifest.Matches[0].Groups[1].Value
  $code = $manifest.Matches[0].Groups[2].Value

  $props = (Resolve-Path 'android/local.properties').Path
  $raw = [IO.File]::ReadAllText($props)
  foreach ($item in @(@('versionName', $version), @('versionCode', $code))) {
    $key = 'flutter.' + $item[0]
    $pattern = '(?m)^' + [regex]::Escape($key) + '=[^\r\n]*'
    $value = $key + '=' + $item[1]
    if ($raw -match $pattern) {
      $raw = $raw -replace $pattern, $value
    } else {
      $raw += "`n$value`n"
    }
  }
  [IO.File]::WriteAllText($props, $raw)

  $buildArgs = @('build', 'apk', "--$Mode")
  if (-not [string]::IsNullOrWhiteSpace($UpdateBaseUrl)) {
    $buildArgs += "--dart-define=UPDATE_BASE_URL=$UpdateBaseUrl"
  }
  $buildArgs += "--dart-define=UPDATE_APP_SLUG=$AppSlug"
  if ($AllowHttpUpdate) {
    $buildArgs += '--dart-define=ALLOW_HTTP_UPDATE=true'
  }
  Write-Host "Building Android APK ($Mode): flutter $($buildArgs -join ' ')"
  & flutter @buildArgs
  if ($LASTEXITCODE) { throw "Android $Mode build failed" }

  $primarySource = "build/app/outputs/flutter-apk/app-$Mode.apk"
  $fallbackSource = "build/app/outputs/apk/$Mode/app-$Mode.apk"
  if (Test-Path -LiteralPath $primarySource -PathType Leaf) {
    $source = (Resolve-Path -LiteralPath $primarySource).Path
  } elseif (Test-Path -LiteralPath $fallbackSource -PathType Leaf) {
    $source = (Resolve-Path -LiteralPath $fallbackSource).Path
  } else {
    throw "Built APK not found at '$primarySource' or '$fallbackSource'."
  }

  $aapt = Join-Path $env:ANDROID_HOME 'build-tools\36.0.0\aapt.exe'
  if (-not (Test-Path -LiteralPath $aapt -PathType Leaf)) {
    throw "aapt.exe not found at '$aapt'."
  }
  $badging = & $aapt dump badging $source
  if ($LASTEXITCODE -ne 0) {
    throw "aapt dump badging failed for '$source'."
  }
  $info = $badging | Where-Object { $_ -match '^package:' } | Select-Object -First 1
  if (-not $info -or
      -not $info.Contains("name='cn.jiapu.jiapu'") -or
      -not $info.Contains("versionName='$version'") -or
      -not $info.Contains("versionCode='$code'")) {
    throw "APK metadata mismatch. Expected name='cn.jiapu.jiapu' versionName='$version' versionCode='$code'. Got: $info"
  }

  $dest = Join-Path $PSScriptRoot 'release'
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $apk = Join-Path $dest "jiapu-$version-$Mode.apk"
  Copy-Item -LiteralPath $source -Destination $apk -Force

  $sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
  $localSha256 = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($sourceHash -ne $localSha256) {
    throw 'APK copy failed: SHA-256 mismatch'
  }
  $fileSize = (Get-Item -LiteralPath $apk).Length

  Write-Host "APK    $apk"
  Write-Host "SHA256 $localSha256"
  Write-Host "SIZE   $fileSize bytes"

  if ($Publish) {
    Add-Type -AssemblyName System.Net.Http
    if ([System.Net.ServicePointManager]::SecurityProtocol -ne [System.Net.SecurityProtocolType]::SystemDefault) {
      [System.Net.ServicePointManager]::SecurityProtocol = `
        [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    }

    $endpoint = "$($PublishUrl.TrimEnd('/'))/api/publish/software/$AppSlug/releases"
    Write-Host "Publishing to $endpoint ..."

    $httpClient = $null
    $multipart = $null
    $fileStream = $null
    $fileContent = $null
    $response = $null
    try {
      $httpClient = New-Object System.Net.Http.HttpClient
      $httpClient.Timeout = [TimeSpan]::FromMinutes(10)
      $httpClient.DefaultRequestHeaders.Authorization = `
        New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $PublishToken)

      $multipart = New-Object System.Net.Http.MultipartFormDataContent

      $fields = New-Object 'System.Collections.Generic.List[object]'
      $fields.Add(@('channel', $Channel))
      if ($null -ne $UpdateEnabled) {
        $enabledText = if ($UpdateEnabled) { 'true' } else { 'false' }
        $fields.Add(@('updateEnabled', $enabledText))
      }
      $forceText = if ($ForceUpdate) { 'true' } else { 'false' }
      $fields.Add(@('forceUpdate', $forceText))
      if ($null -ne $MinSupportedCode) {
        $fields.Add(@('minSupportedCode', [string]$MinSupportedCode))
      }
      if (-not [string]::IsNullOrEmpty($Changelog)) {
        $fields.Add(@('changelog', $Changelog))
      }
      $fields.Add(@('version', $version))
      $fields.Add(@('versionCode', $code))
      $fields.Add(@('platform', 'android'))
      $fields.Add(@('arch', 'auto'))

      foreach ($pair in $fields) {
        $fieldName = [string]$pair[0]
        $strContent = New-Object System.Net.Http.StringContent([string]$pair[1], [System.Text.Encoding]::UTF8)
        $disposition = New-Object System.Net.Http.Headers.ContentDispositionHeaderValue('form-data')
        $disposition.Name = '"' + $fieldName + '"'
        $strContent.Headers.ContentDisposition = $disposition
        $multipart.Add($strContent)
      }

      $fileStream = [System.IO.File]::OpenRead($apk)
      $fileContent = New-Object System.Net.Http.StreamContent($fileStream)
      $fileContent.Headers.ContentType = `
        [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/vnd.android.package-archive')
      $apkFileName = [System.IO.Path]::GetFileName($apk)
      $fileDisposition = New-Object System.Net.Http.Headers.ContentDispositionHeaderValue('form-data')
      $fileDisposition.Name = '"file"'
      $fileDisposition.FileName = '"' + $apkFileName + '"'
      $fileContent.Headers.ContentDisposition = $fileDisposition
      $multipart.Add($fileContent)

      $response = $httpClient.PostAsync($endpoint, $multipart).GetAwaiter().GetResult()
      $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()

      if (-not $response.IsSuccessStatusCode) {
        throw "Publish failed (HTTP $([int]$response.StatusCode) $($response.ReasonPhrase)): $body"
      }

      $json = $body | ConvertFrom-Json
      if ($null -eq $json -or $json.code -ne 0) {
        throw "Publish API returned non-zero code: $body"
      }

      $remoteSha256 = ''
      if ($null -ne $json.data -and $null -ne $json.data.sha256) {
        $remoteSha256 = ([string]$json.data.sha256).ToLowerInvariant()
      }
      if ($remoteSha256 -ne $localSha256) {
        throw "Published SHA-256 mismatch! Local: $localSha256, Server: $remoteSha256"
      }

      $adminUrl = "$($PublishUrl.TrimEnd('/'))/admin"
      if ($null -ne $json.data -and
          $null -ne $json.data.PSObject.Properties['adminUrl'] -and
          -not [string]::IsNullOrWhiteSpace([string]$json.data.adminUrl)) {
        $adminUrl = [string]$json.data.adminUrl
      }

      Write-Host 'PUBLISH OK'
      Write-Host "  Release ID    : $($json.data.id)"
      Write-Host "  Version       : $($json.data.version) ($($json.data.versionCode))"
      Write-Host "  Channel       : $($json.data.channel)"
      Write-Host "  UpdateEnabled : $($json.data.updateEnabled)"
      Write-Host "  SHA256        : $remoteSha256 (verified)"
      Write-Host "  Admin URL     : $adminUrl"
    } finally {
      if ($null -ne $response) { $response.Dispose() }
      if ($null -ne $multipart) { $multipart.Dispose() }
      if ($null -ne $fileContent) { $fileContent.Dispose() }
      if ($null -ne $fileStream) { $fileStream.Dispose() }
      if ($null -ne $httpClient) { $httpClient.Dispose() }
    }
  }
} finally {
  Pop-Location
}
