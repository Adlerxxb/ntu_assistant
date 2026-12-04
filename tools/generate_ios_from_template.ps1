# 从 Flutter SDK 自带的 iOS 模板生成 ios/ 工程目录。
#
# 背景：本机沙箱里 `flutter create` 会卡死（等待工具锁/子进程），但 SDK 里的
# 模板就是 flutter create 用的同一套文件，手动渲染占位符即可得到等价工程。
# 生成后仍建议在 macOS 上执行一次 `flutter pub get && cd ios && pod install` 校正。
#
# 用法：pwsh tools/generate_ios_from_template.ps1

$ErrorActionPreference = 'Stop'

# 项目根 = 本脚本所在 tools/ 的上一级
$projectRoot = Split-Path -Parent $PSScriptRoot
if (-not $projectRoot) { $projectRoot = (Get-Location).Path }

# Flutter SDK 根目录：优先环境变量 FLUTTER_ROOT，其次从 PATH 上的 flutter(.bat) 反推
$flutterRoot = $env:FLUTTER_ROOT
if (-not $flutterRoot) {
  $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
  if ($flutterCmd) {
    # <flutter>/bin/flutter.bat -> <flutter>
    $flutterRoot = Split-Path -Parent (Split-Path -Parent $flutterCmd.Source)
  }
}
if (-not $flutterRoot -or -not (Test-Path $flutterRoot)) {
  throw '找不到 Flutter SDK：请设置环境变量 FLUTTER_ROOT，或把 flutter 加入 PATH'
}

$templateDir = Join-Path $flutterRoot 'packages\flutter_tools\templates\app\ios.tmpl'
$podTemplate = Join-Path $flutterRoot 'packages\flutter_tools\templates\cocoapods\Podfile-ios'
if (-not (Test-Path $templateDir)) { throw "找不到 iOS 模板：$templateDir" }
$dst = Join-Path $projectRoot 'ios'

# 与 flutter create 保持一致的占位符取值（org=cn.tongda，项目名 ntu_assistant）
$flags = @{
  hasIosDevelopmentTeam        = $false   # 不写 DEVELOPMENT_TEAM，签名在 Xcode 里选
  withPlatformChannelPluginHook = $false  # App 模板（非插件），走 {{^...}} 分支
  withSwiftPackageManager      = $false   # 用 CocoaPods（更成熟）
}
$simple = @{
  '{{projectName}}'          = 'ntu_assistant'
  '{{titleCaseProjectName}}' = '通大课表'
  '{{iosIdentifier}}'        = 'cn.tongda.ntuAssistant'
  '{{iosDevelopmentTeam}}'   = ''
  '{{pluginProjectName}}'    = 'ntu_assistant'
  '{{pluginClass}}'          = 'NtuAssistantPlugin'
}

function Render-Mustache {
  param([string]$Text)
  $single = [System.Text.RegularExpressions.RegexOptions]::Singleline
  # section 定义：{{#flag}}...{{/flag}}（条件为真保留）与 {{^flag}}...{{/flag}}（条件为假保留）
  $sections = @(
    @{ P = '\{\{#([A-Za-z0-9_]+)\}\}((?:(?!\{\{[#\^/]).)*?)\{\{/\1\}\}'; Keep = $true },
    @{ P = '\{\{\^([A-Za-z0-9_]+)\}\}((?:(?!\{\{[#\^/]).)*?)\{\{/\1\}\}'; Keep = $false }
  )
  # 反复处理最内层 section（多行 body 需要 Singleline，否则 `.` 不跨行匹配不到）
  while ($true) {
    $before = $Text
    foreach ($item in $sections) {
      $pattern = $item.P
      $keep = $item.Keep
      $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{
        param($m)
        $name = $m.Groups[1].Value
        $body = $m.Groups[2].Value
        $enabled = [bool]$flags[$name]
        if ($enabled -eq $keep) { return $body } else { return '' }
      }
      $Text = [regex]::Replace($Text, $pattern, $evaluator, $single)
    }
    if ($Text -eq $before) { break }
  }
  return $Text
}

if (Test-Path -LiteralPath $dst) {
  throw "目标目录已存在：$dst（先手动删掉或改名再跑）"
}

$files = Get-ChildItem -LiteralPath $templateDir -Recurse -File
foreach ($file in $files) {
  $relative = $file.FullName.Substring($templateDir.Length + 1)
  $targetRelative = $relative
  if ($targetRelative.EndsWith('.png.img.tmpl')) {
    $targetRelative = $targetRelative.Substring(0, $targetRelative.Length - '.png.img.tmpl'.Length) + '.png'
  } elseif ($targetRelative.EndsWith('.tmpl')) {
    $targetRelative = $targetRelative.Substring(0, $targetRelative.Length - '.tmpl'.Length)
  }
  $targetPath = Join-Path $dst $targetRelative
  New-Item -ItemType Directory -Path (Split-Path -Parent $targetPath) -Force | Out-Null

  $isBinary = $relative.EndsWith('.png.img.tmpl')
  if ($isBinary) {
    Copy-Item -LiteralPath $file.FullName -Destination $targetPath -Force
    continue
  }

  $content = [System.IO.File]::ReadAllText($file.FullName)
  $content = Render-Mustache -Text $content
  foreach ($key in $simple.Keys) { $content = $content.Replace($key, $simple[$key]) }
  [System.IO.File]::WriteAllText($targetPath, $content, (New-Object System.Text.UTF8Encoding($false)))
}

# Podfile：用官方模板，打开 platform 并固定 15.0（Flutter 3.50 模板的 deployment target）
$podfile = [System.IO.File]::ReadAllText($podTemplate)
$podfile = $podfile.Replace("# platform :ios, '15.0'", "platform :ios, '15.0'")
[System.IO.File]::WriteAllText((Join-Path $dst 'Podfile'), $podfile, (New-Object System.Text.UTF8Encoding($false)))

Write-Host "ios/ 生成完成："
Get-ChildItem -LiteralPath $dst -Recurse -File | ForEach-Object { '  ' + $_.FullName.Substring($dst.Length + 1) }
