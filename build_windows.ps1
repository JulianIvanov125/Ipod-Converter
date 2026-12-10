# Windows-версия iPod Converter: окно WinUI 3 (windows/WinUI) + Swift-движок (iPodConverter.exe serve) + ffmpeg.
# Запускать на Windows. Нужны: Swift для Windows, Visual Studio Build Tools (C++ для ARM64/x64 и Windows SDK), .NET SDK 9;
# ffmpeg.exe и ffprobe.exe нужной архитектуры — папка в -FFmpegDir (или в PATH); лучше сборка BtbN «gpl-shared»
# (ffmpeg-n8.1-latest-win64-gpl-shared-8.1.zip / -winarm64-gpl-shared-): её DLL копируются вместе с exe.
#   powershell -ExecutionPolicy Bypass -File build_windows.ps1 -Arch x64 -FFmpegDir C:\Tools\ffmpeg-win64\bin
# На ARM64-машине x64 собирается кросс-компиляцией (и запускается там же через эмуляцию — можно проверить).
# Результат: build-windows\<arch>\iPod Converter\ и архив build-windows\iPod-Converter-<версия>-Windows-<arch>.zip;
# с -Installer — ещё build-windows\iPod-Converter-<версия>-Windows-<arch>-Setup.exe (нужен Inno Setup 6: winget install JRSoftware.InnoSetup).
param(
    [ValidateSet("arm64", "x64")][string]$Arch = $(if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "x64" }),
    [string]$FFmpegDir = "",
    [string]$Version = "",  # по умолчанию — из Info.plist
    [switch]$Installer      # ещё и установщик Setup.exe (Inno Setup 6)
)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

# Версия — та же, что у Mac-приложения (Info.plist поднимает release.sh).
$plist = Get-Content Info.plist -Raw
$version = if ($Version) { $Version } else { [regex]::Match($plist, "<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>").Groups[1].Value }
$triple = if ($Arch -eq "arm64") { "aarch64-unknown-windows-msvc" } else { "x86_64-unknown-windows-msvc" }
$out = Join-Path $PSScriptRoot "build-windows\$Arch"
$dist = Join-Path $out "iPod Converter"
$engineDir = Join-Path $dist "engine"

Write-Host "== Swift engine $version ($triple)"
# Рантайм Swift вшит в exe (-static-stdlib): устанавливать Swift пользователю не нужно, DLL рядом не нужны.
swift build -c release --build-system native --triple $triple --scratch-path ".build-win-$Arch" -Xswiftc -static-stdlib
if ($LASTEXITCODE -ne 0) { throw "swift build failed" }

Write-Host "== WinUI window ($Arch)"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
dotnet publish windows\WinUI\iPodConverter.WinUI.csproj -c Release -r "win-$Arch" -p:Platform=$($Arch.ToUpper()) -p:Version=$version -o $dist
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

Write-Host "== engine + ffmpeg"
New-Item -ItemType Directory -Force $engineDir | Out-Null
Copy-Item ".build-win-$Arch\$triple\release\iPodConverter.exe" $engineDir
if (-not $FFmpegDir) { $FFmpegDir = Split-Path ((Get-Command ffmpeg.exe -ErrorAction SilentlyContinue).Source) }
foreach ($t in "ffmpeg.exe", "ffprobe.exe") {
    $src = Join-Path $FFmpegDir $t
    if (-not (Test-Path $src)) { throw "$t not found in $FFmpegDir" }
    Copy-Item $src $engineDir
}
# Сборка ffmpeg с общими библиотеками (BtbN «-gpl-shared»): ffmpeg.exe и ffprobe.exe маленькие, кодеки в DLL —
# одна копия на оба, а не две по 160 МБ. Статическая сборка без DLL тоже подходит.
Get-ChildItem $FFmpegDir -Filter *.dll | Copy-Item -Destination $engineDir
Copy-Item LICENSE, THIRD_PARTY_NOTICES.md $dist

Write-Host "== zip"
$zip = Join-Path $PSScriptRoot "build-windows\iPod-Converter-$version-Windows-$Arch.zip"
if (Test-Path $zip) { Remove-Item $zip }
tar.exe -a -c -f $zip -C $out "iPod Converter"
if ($LASTEXITCODE -ne 0) { throw "zip failed" }
$size = (Get-Item $zip).Length / 1MB
Write-Host ("Done: {0}  ({1:N0} MB)" -f $zip, $size)

if ($Installer) {
    Write-Host "== installer"
    $iscc = @((Get-Command ISCC.exe -ErrorAction SilentlyContinue).Source,
              "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe",
              "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $iscc) { throw "Inno Setup 6 (ISCC.exe) not found: winget install JRSoftware.InnoSetup" }
    & $iscc /Q "/DAppVersion=$version" "/DArch=$Arch" "/DSourceDir=$dist" "/DOutputDir=$(Join-Path $PSScriptRoot 'build-windows')" windows\installer.iss
    if ($LASTEXITCODE -ne 0) { throw "installer failed" }
    $setup = Join-Path $PSScriptRoot "build-windows\iPod-Converter-$version-Windows-$Arch-Setup.exe"
    Write-Host ("Done: {0}  ({1:N0} MB)" -f $setup, ((Get-Item $setup).Length / 1MB))
}
