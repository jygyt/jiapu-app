param(
  [string]$Tag = '',
  [string]$Title = '',
  [string]$ApkPath = '',
  [string]$Repo = '',
  [string]$Token = '',
  [string]$Notes = '',
  [string]$NotesFile = '',
  [string]$TargetCommitish = '',
  [switch]$Build,
  [switch]$AllowHttpUpdate,
  [switch]$SkipTests,
  [switch]$Draft,
  [switch]$Prerelease,
  [switch]$Overwrite,
  [switch]$NoPushTag,
  [switch]$AllowDirty,
  [switch]$SkipApkVerify,
  [switch]$DryRun,
  [string]$ApiBaseUrl = ''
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
    [string[]]$EnvNames,
    [hashtable]$DotEnv,
    [string]$DefaultValue = ''
  )
  if (-not [string]::IsNullOrWhiteSpace($ParamValue)) {
    return $ParamValue.Trim()
  }
  foreach ($envName in $EnvNames) {
    $envVal = [Environment]::GetEnvironmentVariable($envName)
    if (-not [string]::IsNullOrWhiteSpace($envVal)) {
      return $envVal.Trim()
    }
  }
  foreach ($envName in $EnvNames) {
    if ($DotEnv.ContainsKey($envName) -and -not [string]::IsNullOrWhiteSpace([string]$DotEnv[$envName])) {
      return ([string]$DotEnv[$envName]).Trim()
    }
  }
  return $DefaultValue
}

function Invoke-Native {
  param(
    [string]$FilePath,
    [string[]]$Arguments = @()
  )
  $prevPref = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $rawOutput = & $FilePath @Arguments 2>&1
    $exitCode = $LASTEXITCODE
  } finally {
    $ErrorActionPreference = $prevPref
  }
  $lines = New-Object 'System.Collections.Generic.List[string]'
  foreach ($item in @($rawOutput)) {
    if ($null -ne $item) {
      $lines.Add($item.ToString())
    }
  }
  return [PSCustomObject]@{
    ExitCode = $exitCode
    Lines    = @($lines)
    Text     = ($lines -join "`n")
  }
}

function Parse-GitHubRepo {
  param([string]$RemoteUrl)
  if ([string]::IsNullOrWhiteSpace($RemoteUrl)) {
    return ''
  }
  $trimmed = $RemoteUrl.Trim()
  if ($trimmed -match '^https?://github\.com/([^/\s]+)/([^/\s]+?)(?:\.git)?/?$') {
    return "$($Matches[1])/$($Matches[2])"
  }
  if ($trimmed -match '^git@github\.com:([^/\s]+)/([^/\s]+?)(?:\.git)?$') {
    return "$($Matches[1])/$($Matches[2])"
  }
  if ($trimmed -match '^ssh://git@github\.com/([^/\s]+)/([^/\s]+?)(?:\.git)?/?$') {
    return "$($Matches[1])/$($Matches[2])"
  }
  return ''
}

function Find-AndroidBuildTool {
  param(
    [string]$SdkRoot,
    [string]$ToolName
  )
  $preferred = Join-Path $SdkRoot "build-tools\36.0.0\$ToolName"
  if (Test-Path -LiteralPath $preferred -PathType Leaf) {
    return $preferred
  }
  $btRoot = Join-Path $SdkRoot 'build-tools'
  if (-not (Test-Path -LiteralPath $btRoot -PathType Container)) {
    return ''
  }
  $dirs = Get-ChildItem -LiteralPath $btRoot -Directory | Sort-Object Name -Descending
  foreach ($dir in $dirs) {
    $candidate = Join-Path $dir.FullName $ToolName
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
      return $candidate
    }
  }
  return ''
}

function Invoke-GitHubJson {
  param(
    [System.Net.Http.HttpClient]$Client,
    [string]$Method,
    [string]$Url,
    [object]$Payload = $null
  )
  $request = $null
  $response = $null
  try {
    $httpMethod = New-Object System.Net.Http.HttpMethod($Method)
    $request = New-Object System.Net.Http.HttpRequestMessage($httpMethod, $Url)
    if ($null -ne $Payload) {
      $jsonText = $Payload | ConvertTo-Json -Depth 6
      $request.Content = New-Object System.Net.Http.StringContent(
        $jsonText,
        [System.Text.Encoding]::UTF8,
        'application/json'
      )
    }
    $response = $Client.SendAsync($request).GetAwaiter().GetResult()
    $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    $parsed = $null
    if (-not [string]::IsNullOrWhiteSpace($body)) {
      try {
        $parsed = $body | ConvertFrom-Json
      } catch {
        $parsed = $null
      }
    }
    return [PSCustomObject]@{
      StatusCode = [int]$response.StatusCode
      Reason     = $response.ReasonPhrase
      IsSuccess  = $response.IsSuccessStatusCode
      Body       = $body
      Json       = $parsed
    }
  } finally {
    if ($null -ne $response) { $response.Dispose() }
    if ($null -ne $request) { $request.Dispose() }
  }
}

function Format-GitHubError {
  param(
    [string]$Action,
    [object]$Result
  )
  $detail = $Result.Body
  if ($null -ne $Result.Json -and $null -ne $Result.Json.PSObject.Properties['message']) {
    $detail = [string]$Result.Json.message
    if ($null -ne $Result.Json.PSObject.Properties['errors'] -and $null -ne $Result.Json.errors) {
      $errJson = $Result.Json.errors | ConvertTo-Json -Compress -Depth 4
      $detail = "$detail ($errJson)"
    }
  }
  $hint = ''
  if ($Result.StatusCode -eq 401) {
    $hint = ' Check that JIAPU_GITHUB_TOKEN is valid and not expired.'
  } elseif ($Result.StatusCode -eq 403 -or $Result.StatusCode -eq 404) {
    $hint = ' Ensure the token has "Contents: Read and write" permission on this repository.'
  }
  return "$Action failed (HTTP $($Result.StatusCode) $($Result.Reason)): $detail.$hint"
}

if ($NotesFile) {
  if ($Notes) {
    throw 'Specify either -Notes or -NotesFile, not both.'
  }
  if (-not (Test-Path -LiteralPath $NotesFile -PathType Leaf)) {
    throw "Notes file not found: $NotesFile"
  }
  $resolvedNotesPath = (Resolve-Path -LiteralPath $NotesFile).Path
  $Notes = [IO.File]::ReadAllText($resolvedNotesPath, [System.Text.Encoding]::UTF8)
}

$dotEnvPath = Join-Path $PSScriptRoot '.env.publish'
$dotEnv = Read-DotEnvFile -Path $dotEnvPath

$Token = Resolve-Setting -ParamValue $Token -EnvNames @('JIAPU_GITHUB_TOKEN', 'GITHUB_TOKEN', 'GH_TOKEN') -DotEnv $dotEnv
$Repo = Resolve-Setting -ParamValue $Repo -EnvNames @('JIAPU_GITHUB_REPO') -DotEnv $dotEnv
$ApiBaseUrl = Resolve-Setting -ParamValue $ApiBaseUrl -EnvNames @('JIAPU_GITHUB_API_URL') -DotEnv $dotEnv -DefaultValue 'https://api.github.com'
$ApiBaseUrl = $ApiBaseUrl.TrimEnd('/')

$apiUri = [System.Uri]$ApiBaseUrl
$isHttpsApi = $apiUri.Scheme -eq 'https'
$isLocalHttpApi = ($apiUri.Scheme -eq 'http') -and ($apiUri.Host -eq '127.0.0.1' -or $apiUri.Host -eq 'localhost')
if (-not $isHttpsApi -and -not $isLocalHttpApi) {
  throw "Refusing insecure GitHub API URL '$ApiBaseUrl'. Use https:// (http:// is allowed only for localhost testing)."
}

if ([string]::IsNullOrWhiteSpace($env:JAVA_HOME) -and (Test-Path -LiteralPath 'C:\opt\jdk' -PathType Container)) {
  $env:JAVA_HOME = 'C:\opt\jdk'
}
if ([string]::IsNullOrWhiteSpace($env:ANDROID_HOME) -and (Test-Path -LiteralPath 'C:\opt\android-sdk' -PathType Container)) {
  $env:ANDROID_HOME = 'C:\opt\android-sdk'
}
if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME)) {
  $env:Path = "$env:JAVA_HOME\bin;$env:Path"
}

Push-Location $PSScriptRoot
try {
  if ([string]::IsNullOrWhiteSpace($Repo)) {
    $remoteRes = Invoke-Native -FilePath 'git' -Arguments @('remote', 'get-url', 'origin')
    if ($remoteRes.ExitCode -ne 0) {
      throw "Could not determine GitHub repository from git origin. Pass -Repo 'owner/repo'."
    }
    $Repo = Parse-GitHubRepo -RemoteUrl ($remoteRes.Lines | Select-Object -First 1)
  }
  if ($Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') {
    throw "Invalid GitHub repository '$Repo'. Expected format 'owner/repo'."
  }

  $manifest = Select-String -Path 'pubspec.yaml' -Pattern '^version:\s*([^+\s]+)\+(\d+)'
  if (-not $manifest) {
    throw 'Missing app version in pubspec.yaml'
  }
  $version = $manifest.Matches[0].Groups[1].Value
  $code = $manifest.Matches[0].Groups[2].Value

  if ($Build) {
    $buildScript = Join-Path $PSScriptRoot 'build-android.ps1'
    if (-not (Test-Path -LiteralPath $buildScript -PathType Leaf)) {
      throw "Build script not found: $buildScript"
    }
    $buildParams = @{ Mode = 'release' }
    if ($AllowHttpUpdate) { $buildParams['AllowHttpUpdate'] = $true }
    if ($SkipTests) { $buildParams['SkipTests'] = $true }
    if ($DryRun) {
      $flags = ($buildParams.Keys | ForEach-Object { "-$_ $($buildParams[$_])" }) -join ' '
      Write-Host "[DRY-RUN] Would build release APK via build-android.ps1 ($flags)"
    } else {
      Write-Host 'Building release APK via build-android.ps1 ...'
      & $buildScript @buildParams
    }
  }

  $usingDefaultApk = [string]::IsNullOrWhiteSpace($ApkPath)
  if ($usingDefaultApk) {
    $ApkPath = Join-Path $PSScriptRoot "release\jiapu-$version-release.apk"
  }
  if (-not (Test-Path -LiteralPath $ApkPath -PathType Leaf)) {
    throw "Release APK not found at '$ApkPath'. Run '.\build-android.ps1' first or pass -Build / -ApkPath."
  }
  $apk = (Resolve-Path -LiteralPath $ApkPath).Path
  $apkFileName = [System.IO.Path]::GetFileName($apk)

  if ($apkFileName -match '-debug\.apk$' -or $apkFileName -notmatch '\.apk$') {
    throw "Refusing to upload '$apkFileName'. Only release .apk files are allowed."
  }

  $apkVersionName = $version
  $apkVersionCode = $code
  $certSha256 = ''

  if (-not $SkipApkVerify) {
    $aapt = Find-AndroidBuildTool -SdkRoot $env:ANDROID_HOME -ToolName 'aapt.exe'
    if ([string]::IsNullOrWhiteSpace($aapt)) {
      throw "aapt.exe not found under '$env:ANDROID_HOME\build-tools'. Set ANDROID_HOME or pass -SkipApkVerify."
    }
    $badgingRes = Invoke-Native -FilePath $aapt -Arguments @('dump', 'badging', $apk)
    if ($badgingRes.ExitCode -ne 0) {
      throw "aapt dump badging failed for '$apk': $($badgingRes.Text)"
    }
    $pkgLine = $badgingRes.Lines | Where-Object { $_ -match '^package:' } | Select-Object -First 1
    if (-not $pkgLine -or -not $pkgLine.Contains("name='cn.jiapu.jiapu'")) {
      throw "APK package name mismatch. Expected name='cn.jiapu.jiapu'. Got: $pkgLine"
    }
    if ($pkgLine -match "versionName='([^']+)'") {
      $apkVersionName = $Matches[1]
    }
    if ($pkgLine -match "versionCode='([^']+)'") {
      $apkVersionCode = $Matches[1]
    }
    if ($usingDefaultApk -and ($apkVersionName -ne $version -or $apkVersionCode -ne $code)) {
      throw "APK metadata mismatch with pubspec.yaml. Expected versionName='$version' versionCode='$code', got versionName='$apkVersionName' versionCode='$apkVersionCode'. Rebuild with -Build."
    }

    $apksigner = Find-AndroidBuildTool -SdkRoot $env:ANDROID_HOME -ToolName 'apksigner.bat'
    if (-not [string]::IsNullOrWhiteSpace($apksigner)) {
      $signRes = Invoke-Native -FilePath $apksigner -Arguments @('verify', '--print-certs', $apk)
      if ($signRes.ExitCode -ne 0) {
        throw "APK signature verification failed for '$apk': $($signRes.Text)"
      }
      if ($signRes.Text -match 'CN=Android Debug') {
        throw "Refusing to upload debug-signed APK '$apkFileName'. Build a release-signed APK first."
      }
      $certLine = $signRes.Lines | Where-Object { $_ -match 'Signer #1 certificate SHA-256 digest:\s*([0-9a-fA-F]+)' } | Select-Object -First 1
      if ($certLine -and $certLine -match 'SHA-256 digest:\s*([0-9a-fA-F]+)') {
        $certSha256 = $Matches[1].ToLowerInvariant()
      }
    }
  }

  if ([string]::IsNullOrWhiteSpace($Tag)) {
    $Tag = "v$apkVersionName"
  }
  if ($Tag -match '\s') {
    throw "Invalid Git tag '$Tag'. Tag cannot contain whitespace."
  }
  if ([string]::IsNullOrWhiteSpace($Title)) {
    $Title = $Tag
  }

  $localSha256 = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash.ToLowerInvariant()
  $apkSize = (Get-Item -LiteralPath $apk).Length
  $apkSizeMb = [Math]::Round($apkSize / 1MB, 2)
  $shaFilePath = "$apk.sha256"
  $shaFileName = [System.IO.Path]::GetFileName($shaFilePath)
  $shaFileContent = "$localSha256  $apkFileName`n"

  $checksumLines = New-Object 'System.Collections.Generic.List[string]'
  $checksumLines.Add('### APK Verification')
  $checksumLines.Add("- **File**: ``$apkFileName`` ($apkSizeMb MB / $apkSize bytes)")
  $checksumLines.Add("- **Version**: ``$apkVersionName`` (versionCode ``$apkVersionCode``)")
  $checksumLines.Add("- **SHA-256**: ``$localSha256``")
  if (-not [string]::IsNullOrWhiteSpace($certSha256)) {
    $checksumLines.Add("- **Signing Cert SHA-256**: ``$certSha256``")
  }
  $checksumSection = ($checksumLines -join "`n")

  $useAutoNotes = $false
  if ([string]::IsNullOrWhiteSpace($Notes)) {
    $useAutoNotes = $true
    $releaseBody = $checksumSection
  } elseif ($Notes.Contains($localSha256)) {
    $releaseBody = $Notes.TrimEnd()
  } else {
    $releaseBody = "$($Notes.TrimEnd())`n`n---`n`n$checksumSection"
  }

  Write-Host "REPO   $Repo"
  Write-Host "TAG    $Tag (Title: $Title)"
  Write-Host "APK    $apk ($apkSizeMb MB / $apkSize bytes)"
  Write-Host "SHA256 $localSha256"
  if (-not [string]::IsNullOrWhiteSpace($certSha256)) {
    Write-Host "CERT   $certSha256"
  }

  # Inspect local and remote git tag state
  $remoteTagRes = Invoke-Native -FilePath 'git' -Arguments @('ls-remote', '--tags', 'origin', "refs/tags/$Tag", "refs/tags/$Tag^{}")
  if ($remoteTagRes.ExitCode -ne 0 -and -not $DryRun) {
    throw "Failed to query remote tags on origin: $($remoteTagRes.Text)"
  }
  $remoteTagExists = $false
  $remoteTagCommit = ''
  foreach ($line in $remoteTagRes.Lines) {
    if ($line -match "^([0-9a-f]{40})\s+refs/tags/$([regex]::Escape($Tag))\^\{\}$") {
      $remoteTagExists = $true
      $remoteTagCommit = $Matches[1]
    } elseif ($line -match "^([0-9a-f]{40})\s+refs/tags/$([regex]::Escape($Tag))$") {
      $remoteTagExists = $true
      if ([string]::IsNullOrWhiteSpace($remoteTagCommit)) {
        $remoteTagCommit = $Matches[1]
      }
    }
  }

  $localTagRes = Invoke-Native -FilePath 'git' -Arguments @('rev-parse', '-q', '--verify', "refs/tags/$Tag")
  $localTagExists = ($localTagRes.ExitCode -eq 0)
  $localTagCommit = ''
  if ($localTagExists) {
    $derefRes = Invoke-Native -FilePath 'git' -Arguments @('rev-parse', '-q', '--verify', "refs/tags/$Tag^{commit}")
    if ($derefRes.ExitCode -eq 0) {
      $localTagCommit = ($derefRes.Lines | Select-Object -First 1).Trim()
    }
  }

  $tagAction = 'none'
  if ($remoteTagExists) {
    if ($localTagExists -and -not [string]::IsNullOrWhiteSpace($localTagCommit) -and
        -not [string]::IsNullOrWhiteSpace($remoteTagCommit) -and
        $localTagCommit -ne $remoteTagCommit) {
      Write-Warning "Local tag '$Tag' ($localTagCommit) differs from remote tag on origin ($remoteTagCommit). Using remote tag."
    }
    $tagAction = 'remote-exists'
  } elseif ($localTagExists) {
    if ($NoPushTag) {
      $tagAction = 'local-only-nopush'
    } else {
      $tagAction = 'push-existing-local'
    }
  } else {
    if ($NoPushTag) {
      $tagAction = 'skip-tag-creation'
    } else {
      $statusRes = Invoke-Native -FilePath 'git' -Arguments @('status', '--porcelain')
      $isDirty = ($statusRes.Lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -gt 0
      if ($isDirty -and -not $AllowDirty -and [string]::IsNullOrWhiteSpace($TargetCommitish)) {
        if ($DryRun) {
          Write-Warning "Working tree has uncommitted changes. In a real run, commit first, pass -AllowDirty, or pass -TargetCommitish <commit>."
        } else {
          throw "Working tree has uncommitted changes. Commit your changes first, pass -AllowDirty, or pass -TargetCommitish <commit>."
        }
      }
      $tagAction = 'create-and-push'
    }
  }

  if ($DryRun) {
    Write-Host ''
    Write-Host '[DRY-RUN] Validation passed. Planned actions:'
    Write-Host "  1. Checksum file : $shaFilePath"
    Write-Host "     Content       : $($shaFileContent.TrimEnd())"
    Write-Host "  2. Git tag       : $Tag (action: $tagAction)"
    Write-Host "  3. GitHub API    : $ApiBaseUrl/repos/$Repo/releases (draft=$([bool]$Draft), prerelease=$([bool]$Prerelease), overwrite=$([bool]$Overwrite))"
    Write-Host "  4. Upload assets : $apkFileName ($apkSize bytes), $shaFileName"
    Write-Host "  5. Token status  : $(if ([string]::IsNullOrWhiteSpace($Token)) { 'NOT SET (configure JIAPU_GITHUB_TOKEN in .env.publish before publishing)' } else { 'CONFIGURED' })"
    Write-Host 'DRY-RUN OK'
    return
  }

  if ([string]::IsNullOrWhiteSpace($Token)) {
    throw "GitHub token is missing. Set JIAPU_GITHUB_TOKEN in .env.publish (git-ignored), set env var GITHUB_TOKEN / GH_TOKEN, or pass -Token. Create a fine-grained PAT on GitHub for '$Repo' with only 'Contents: Read and write' permission."
  }

  # Write .sha256 checksum file (UTF-8 without BOM)
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  [System.IO.File]::WriteAllText($shaFilePath, $shaFileContent, $utf8NoBom)
  $shaFileSize = (Get-Item -LiteralPath $shaFilePath).Length
  $shaFileHash = (Get-FileHash -LiteralPath $shaFilePath -Algorithm SHA256).Hash.ToLowerInvariant()

  # Create / push Git tag if needed
  switch ($tagAction) {
    'remote-exists' {
      Write-Host "Remote tag '$Tag' already exists on origin."
    }
    'push-existing-local' {
      Write-Host "Pushing existing local tag '$Tag' to origin ..."
      $pushRes = Invoke-Native -FilePath 'git' -Arguments @('push', 'origin', "refs/tags/$Tag")
      if ($pushRes.ExitCode -ne 0) {
        throw "Failed to push tag '$Tag' to origin: $($pushRes.Text)"
      }
    }
    'create-and-push' {
      $tagTarget = if ([string]::IsNullOrWhiteSpace($TargetCommitish)) { 'HEAD' } else { $TargetCommitish }
      Write-Host "Creating annotated tag '$Tag' at $tagTarget ..."
      $tagRes = Invoke-Native -FilePath 'git' -Arguments @('tag', '-a', $Tag, $tagTarget, '-m', "Release $Tag")
      if ($tagRes.ExitCode -ne 0) {
        throw "Failed to create tag '$Tag': $($tagRes.Text)"
      }
      Write-Host "Pushing tag '$Tag' to origin ..."
      $pushRes = Invoke-Native -FilePath 'git' -Arguments @('push', 'origin', "refs/tags/$Tag")
      if ($pushRes.ExitCode -ne 0) {
        throw "Failed to push tag '$Tag' to origin: $($pushRes.Text)"
      }
    }
    default {
      Write-Host "Skipping git tag push ($tagAction)."
    }
  }

  Add-Type -AssemblyName System.Net.Http
  if ([System.Net.ServicePointManager]::SecurityProtocol -ne [System.Net.SecurityProtocolType]::SystemDefault) {
    [System.Net.ServicePointManager]::SecurityProtocol = `
      [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
  }

  $httpClient = $null
  try {
    $httpClient = New-Object System.Net.Http.HttpClient
    $httpClient.Timeout = [TimeSpan]::FromMinutes(15)
    $httpClient.DefaultRequestHeaders.UserAgent.ParseAdd('jiapu-app-release/1.0')
    $httpClient.DefaultRequestHeaders.Accept.ParseAdd('application/vnd.github+json')
    $httpClient.DefaultRequestHeaders.Add('X-GitHub-Api-Version', '2022-11-28')
    $httpClient.DefaultRequestHeaders.Authorization = `
      New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $Token)

    $escapedTag = [uri]::EscapeDataString($Tag)
    $release = $null

    Write-Host "Checking GitHub release for tag '$Tag' on $Repo ..."
    $byTagRes = Invoke-GitHubJson -Client $httpClient -Method 'GET' -Url "$ApiBaseUrl/repos/$Repo/releases/tags/$escapedTag"
    if ($byTagRes.IsSuccess) {
      $release = $byTagRes.Json
    } elseif ($byTagRes.StatusCode -eq 404) {
      # /releases/tags/{tag} does not return draft releases; check recent releases too.
      $listRes = Invoke-GitHubJson -Client $httpClient -Method 'GET' -Url "$ApiBaseUrl/repos/$Repo/releases?per_page=30"
      if (-not $listRes.IsSuccess) {
        throw (Format-GitHubError -Action 'Query GitHub releases' -Result $listRes)
      }
      $release = @($listRes.Json) | Where-Object { $_.tag_name -eq $Tag } | Select-Object -First 1
    } else {
      throw (Format-GitHubError -Action "Query release for tag '$Tag'" -Result $byTagRes)
    }

    if ($null -eq $release) {
      Write-Host "Creating GitHub release '$Tag' ..."
      $createPayload = [ordered]@{
        tag_name               = $Tag
        name                   = $Title
        body                   = $releaseBody
        draft                  = [bool]$Draft
        prerelease             = [bool]$Prerelease
        generate_release_notes = [bool]$useAutoNotes
      }
      if (-not [string]::IsNullOrWhiteSpace($TargetCommitish)) {
        $createPayload['target_commitish'] = $TargetCommitish
      }
      $createRes = Invoke-GitHubJson -Client $httpClient -Method 'POST' -Url "$ApiBaseUrl/repos/$Repo/releases" -Payload $createPayload
      if (-not $createRes.IsSuccess) {
        throw (Format-GitHubError -Action "Create release '$Tag'" -Result $createRes)
      }
      $release = $createRes.Json
    } else {
      Write-Host "Found existing GitHub release #$($release.id) for tag '$Tag' (draft=$($release.draft))."
      if ($Overwrite) {
        $patchPayload = [ordered]@{}
        if ($PSBoundParameters.ContainsKey('Title')) {
          $patchPayload['name'] = $Title
        }
        if ($PSBoundParameters.ContainsKey('Notes') -or $PSBoundParameters.ContainsKey('NotesFile')) {
          $patchPayload['body'] = $releaseBody
        }
        if ($PSBoundParameters.ContainsKey('Draft')) {
          $patchPayload['draft'] = [bool]$Draft
        }
        if ($PSBoundParameters.ContainsKey('Prerelease')) {
          $patchPayload['prerelease'] = [bool]$Prerelease
        }
        if ($patchPayload.Count -gt 0) {
          $patchRes = Invoke-GitHubJson -Client $httpClient -Method 'PATCH' -Url "$ApiBaseUrl/repos/$Repo/releases/$($release.id)" -Payload $patchPayload
          if (-not $patchRes.IsSuccess) {
            throw (Format-GitHubError -Action "Update release #$($release.id)" -Result $patchRes)
          }
          $release = $patchRes.Json
        }
      }
    }

    $uploadBase = ([string]$release.upload_url) -replace '\{.*\}$', ''
    if ([string]::IsNullOrWhiteSpace($uploadBase)) {
      throw 'GitHub release response is missing upload_url.'
    }
    $uploadUri = [System.Uri]$uploadBase
    if ($isHttpsApi -and $uploadUri.Scheme -ne 'https') {
      throw "Refusing insecure upload URL '$uploadBase'."
    }
    if ($apiUri.Host -eq 'api.github.com' -and $uploadUri.Host -ne 'uploads.github.com') {
      throw "Unexpected GitHub upload host '$($uploadUri.Host)'."
    }

    $existingAssets = @()
    if ($null -ne $release.PSObject.Properties['assets'] -and $null -ne $release.assets) {
      $existingAssets = @($release.assets)
    }

    $assetsToUpload = @(
      @{ Path = $apk; Name = $apkFileName; Size = $apkSize; Sha256 = $localSha256; ContentType = 'application/vnd.android.package-archive' },
      @{ Path = $shaFilePath; Name = $shaFileName; Size = $shaFileSize; Sha256 = $shaFileHash; ContentType = 'text/plain; charset=utf-8' }
    )

    $uploadedResults = New-Object 'System.Collections.Generic.List[object]'
    foreach ($asset in $assetsToUpload) {
      $existing = $existingAssets | Where-Object { $_.name -eq $asset.Name } | Select-Object -First 1
      if ($null -ne $existing) {
        if (-not $Overwrite) {
          throw "Asset '$($asset.Name)' already exists on release '$Tag'. Pass -Overwrite to replace it."
        }
        Write-Host "Deleting existing asset '$($asset.Name)' (id=$($existing.id)) ..."
        $delRes = Invoke-GitHubJson -Client $httpClient -Method 'DELETE' -Url "$ApiBaseUrl/repos/$Repo/releases/assets/$($existing.id)"
        if (-not $delRes.IsSuccess) {
          throw (Format-GitHubError -Action "Delete existing asset '$($asset.Name)'" -Result $delRes)
        }
      }

      $uploadUrl = "${uploadBase}?name=$([uri]::EscapeDataString($asset.Name))"
      Write-Host "Uploading $($asset.Name) ($($asset.Size) bytes) ..."

      $fileStream = $null
      $streamContent = $null
      $uploadReq = $null
      $uploadResp = $null
      try {
        $fileStream = [System.IO.File]::OpenRead($asset.Path)
        $streamContent = New-Object System.Net.Http.StreamContent($fileStream)
        $streamContent.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse($asset.ContentType)
        $streamContent.Headers.ContentLength = $asset.Size

        $uploadReq = New-Object System.Net.Http.HttpRequestMessage(
          [System.Net.Http.HttpMethod]::Post,
          $uploadUrl
        )
        $uploadReq.Content = $streamContent

        $uploadResp = $httpClient.SendAsync($uploadReq).GetAwaiter().GetResult()
        $uploadBody = $uploadResp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $uploadJson = $null
        if (-not [string]::IsNullOrWhiteSpace($uploadBody)) {
          try { $uploadJson = $uploadBody | ConvertFrom-Json } catch { $uploadJson = $null }
        }
        if (-not $uploadResp.IsSuccessStatusCode) {
          $errObj = [PSCustomObject]@{
            StatusCode = [int]$uploadResp.StatusCode
            Reason     = $uploadResp.ReasonPhrase
            Body       = $uploadBody
            Json       = $uploadJson
          }
          throw (Format-GitHubError -Action "Upload asset '$($asset.Name)'" -Result $errObj)
        }

        if ($null -eq $uploadJson -or [int64]$uploadJson.size -ne [int64]$asset.Size) {
          $remoteSize = if ($null -ne $uploadJson) { $uploadJson.size } else { 'unknown' }
          throw "Uploaded asset size mismatch for '$($asset.Name)'. Local: $($asset.Size), GitHub: $remoteSize."
        }
        if ($null -ne $uploadJson.PSObject.Properties['digest'] -and -not [string]::IsNullOrWhiteSpace([string]$uploadJson.digest)) {
          $remoteDigest = ([string]$uploadJson.digest).ToLowerInvariant()
          if ($remoteDigest.StartsWith('sha256:')) {
            $remoteSha = $remoteDigest.Substring(7)
            if ($remoteSha -ne $asset.Sha256) {
              throw "Uploaded asset SHA-256 mismatch for '$($asset.Name)'. Local: $($asset.Sha256), GitHub: $remoteSha."
            }
          }
        }
        $uploadedResults.Add($uploadJson)
      } finally {
        if ($null -ne $uploadResp) { $uploadResp.Dispose() }
        if ($null -ne $uploadReq) { $uploadReq.Dispose() }
        if ($null -ne $streamContent) { $streamContent.Dispose() }
        if ($null -ne $fileStream) { $fileStream.Dispose() }
      }
    }

    Write-Host ''
    Write-Host 'GITHUB RELEASE OK'
    Write-Host "  Release URL : $($release.html_url)"
    Write-Host "  Tag         : $($release.tag_name)"
    Write-Host "  Draft       : $($release.draft)"
    Write-Host "  Prerelease  : $($release.prerelease)"
    foreach ($u in $uploadedResults) {
      Write-Host "  Asset       : $($u.name) ($($u.size) bytes)"
      Write-Host "  Download    : $($u.browser_download_url)"
    }
    Write-Host "  APK SHA-256 : $localSha256"
  } finally {
    if ($null -ne $httpClient) { $httpClient.Dispose() }
  }
} finally {
  Pop-Location
}
